import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'recording_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../domain/models.dart';

class VideoRecording {
  final String id, title;
  final ContentItem item;
  final DateTime created;
  final int durationMs, bytes;
  const VideoRecording({
    required this.id,
    required this.title,
    required this.item,
    required this.created,
    required this.durationMs,
    required this.bytes,
  });
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'created': created.toIso8601String(),
    'duration': durationMs,
    'bytes': bytes,
    'itemId': item.id,
    'name': item.name,
    'type': item.type.name,
    'categoryId': item.categoryId,
    'artwork': item.artwork?.toString(),
  };
  factory VideoRecording.fromJson(Map<String, dynamic> data) => VideoRecording(
    id: data['id'],
    title: data['title'],
    created: DateTime.parse(data['created']),
    durationMs: data['duration'],
    bytes: data['bytes'],
    item: ContentItem(
      id: data['itemId'],
      name: data['name'],
      type: ContentType.values.byName(data['type']),
      categoryId: data['categoryId'],
      artwork: data['artwork'] == null ? null : Uri.tryParse(data['artwork']),
    ),
  );
}

/// Media and metadata stay in a separate private directory for each profile.
class VideoRecordings extends ChangeNotifier {
  static final Map<String, VideoRecordings> _instances = {};
  static VideoRecordings forScope(String scope) =>
      _instances.putIfAbsent(scope, () => VideoRecordings(scope));
  @visibleForTesting
  static void attach(String scope, VideoRecordings store) =>
      _instances[scope] = store;
  final String scope;
  final Directory? rootOverride;
  VideoRecordings(this.scope, {this.rootOverride});
  List<VideoRecording> entries = [];
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  final Set<String> active = {};
  final _pendingEncryption = <String>{};
  int get pendingEncryption => _pendingEncryption.length;
  Future<Directory> directory() async {
    final root = rootOverride ?? await getApplicationSupportDirectory();
    final encoded = base64Url.encode(utf8.encode(scope)).replaceAll('=', '');
    return Directory(
      '${root.path}${Platform.pathSeparator}recordings${Platform.pathSeparator}$encoded',
    ).create(recursive: true);
  }

  Future<File?> libraryFile() async =>
      File.fromUri((await directory()).uri.resolve('library.json.enc'));

  Future<File> file(String id) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) {
      throw const FormatException('Invalid recording ID');
    }
    return File(
      '${(await directory()).path}${Platform.pathSeparator}$id.mkv.enc',
    );
  }

  Future<void> load() => _loading ??= _load().catchError((Object error) {
    _loading = null;
    throw error;
  });

  Future<void> _load() async {
    final dir = await directory();
    final index = await RecordingVault.migrateDocument(
      File.fromUri(dir.uri.resolve('index.json')),
    );
    await RecordingVault.migrateDocument(
      File.fromUri(dir.uri.resolve('library.json')),
    );
    if (await index.exists()) {
      entries =
          (jsonDecode(utf8.decode(await RecordingVault.readSmall(index)))
                  as List)
              .map(
                (row) =>
                    VideoRecording.fromJson(Map<String, dynamic>.from(row)),
              )
              .toList();
      for (final row in entries) {
        try {
          await _migrate(row);
        } catch (_) {
          // One damaged or oversized legacy file must not block the others.
          _pendingEncryption.add(row.id);
        }
      }
    }
  }

  // Keep the original until the closed, authenticated copy has been read
  // back in full. A restart between rename and delete is safe.
  Future<void> _migrate(VideoRecording row) async {
    final target = await file(row.id);
    final old = File(target.path.substring(0, target.path.length - 4));
    if (!await old.exists()) {
      await _removePreview(old);
      return;
    }
    if (await old.length() != row.bytes) {
      throw const FormatException('Incomplete legacy recording');
    }
    final vault = await RecordingVault.open(
      target,
      create: !await target.exists(),
    );
    final temp = File('${target.path}.migrating');
    try {
      final exists = await target.exists();
      if (!exists) await vault.write(temp, old.openRead());
      final original = await sha256.bind(old.openRead()).single;
      final copy = await sha256
          .bind(vault.read(exists ? target : temp, row.bytes))
          .single;
      if (original != copy) {
        throw const FormatException('Recording verification failed');
      }
      if (!exists) await temp.rename(target.path);
      await old.delete();
      await _removePreview(old);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  static Future<void> migrateLibraries() async {
    final base = await getApplicationSupportDirectory();
    final root = Directory.fromUri(base.uri.resolve('recordings/'));
    if (!await root.exists()) return;
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory) continue;
      try {
        final name = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
        final scope = utf8.decode(base64Url.decode(base64Url.normalize(name)));
        await forScope(scope).load();
      } catch (_) {
        // Preserve the original and retry when this library is opened.
      }
    }
  }

  Future<T> _queue<T>(Future<T> Function() operation) {
    final next = _writes.then((_) => operation());
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _save(List<VideoRecording> rows) async {
    final dir = await directory();
    final index = File.fromUri(dir.uri.resolve('index.json.enc'));
    await RecordingVault.saveSmall(
      index,
      utf8.encode(jsonEncode(rows.map((row) => row.toJson()).toList())),
    );
    entries = rows;
    notifyListeners();
  }

  Future<String> reserve() async {
    await load();
    final id =
        '${DateTime.now().microsecondsSinceEpoch}_${Random.secure().nextInt(1 << 30)}';
    active.add(id);
    return id;
  }

  Future<void> finish(
    String id,
    ContentItem item,
    String title,
    Duration duration,
  ) => _queue(() async {
    await load();
    final media = await file(id);
    final encoded = await media.exists() ? await media.length() : 0;
    final bytes = encoded > RecordingVault.overhead
        ? RecordingVault.plainLength(encoded)
        : 0;
    if (bytes < 1024) {
      throw const FileSystemException(
        'The stream did not produce a playable recording.',
      );
    }
    final vault = await RecordingVault.open(media);
    await vault.read(media, bytes, start: bytes - 1).drain<void>();
    await _save([
      VideoRecording(
        id: id,
        title: title,
        item: item,
        created: DateTime.now(),
        durationMs: duration.inMilliseconds,
        bytes: bytes,
      ),
      ...entries,
    ]);
    active.remove(id);
  });
  Future<void> discard(String id) => _queue(() async {
    final media = await file(id);
    if (await media.exists()) await media.delete();
    active.remove(id);
  });

  /// Only expose a completed download after verification. Use the same queue
  /// as recording completion and deletion so parallel captures are retained.
  Future<void> importVerified(VideoRecording row, File temporary) =>
      _queue(() async {
        await load();
        final target = await file(row.id);
        if (active.contains(row.id) ||
            entries.any((e) => e.id == row.id) ||
            await target.exists()) {
          throw const FileSystemException('Recording already exists');
        }
        if (RecordingVault.plainLength(await temporary.length()) != row.bytes) {
          throw const FormatException();
        }
        await temporary.rename(target.path);
        try {
          await _save(
            [row, ...entries]..sort((a, b) => b.created.compareTo(a.created)),
          );
        } catch (_) {
          await target.delete();
          rethrow;
        }
      });
  Future<void> _removePreview(File media) async {
    for (final suffix in [
      '.jpg',
      '.jpg.tmp.jpg',
      '.preview.json',
      '.jpg.enc',
      '.preview.json.enc',
    ]) {
      try {
        final file = File(media.path + suffix);
        if (await file.exists()) await file.delete();
      } on FileSystemException {
        // A stale cache file must not prevent removing the recording.
      }
    }
  }

  Future<void> _deleteMedia(String id) async {
    final media = await file(id);
    if (_pendingEncryption.contains(id)) {
      final old = File(media.path.substring(0, media.path.length - 4));
      if (await old.exists()) await old.delete();
      await _removePreview(old);
      _pendingEncryption.remove(id);
    }
    if (await media.exists()) await media.delete();
    await _removePreview(media);
  }

  Future<void> delete(VideoRecording entry) => _queue(() async {
    await load();
    await _deleteMedia(entry.id);
    await _save(entries.where((row) => row.id != entry.id).toList());
  });
  Future<void> deleteAll() => _queue(() async {
    await load();
    if (active.isNotEmpty) {
      throw StateError('Stop recording before deleting all recordings.');
    }
    final remaining = List<VideoRecording>.of(entries);
    for (final row in List<VideoRecording>.of(entries)) {
      await _deleteMedia(row.id);
      remaining.remove(row);
      await _save(List.of(remaining));
    }
  });
}
