import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../data/recording_vault.dart';
import 'package:crypto/crypto.dart';
import '../data/video_recordings.dart';
import 'drive_sync_store.dart';
import 'sync_categories.dart';
import 'sync_config.dart';
import 'sync_crypto.dart';
import 'sync_document.dart';

/// Independent from the small settings journal so older clients never see
/// video parts. Recordings are immutable and deletions are local only.
class RecordingSync {
  final DriveSyncStore drive;
  final SyncCrypto crypto;
  final Set<String> completed;
  final void Function() check;
  final void Function(String) progress;
  RecordingSync(
    this.drive,
    this.crypto,
    this.completed,
    this.check,
    this.progress,
  );
  static const partSize = 3 * 1024 * 1024;
  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static String _key(String scope, String id) => _hash(jsonEncode([scope, id]));
  static String _prefix(String scope) =>
      'stremora_rec_manifest_${_hash(scope)}_';

  Future<void> run(
    VideoRecordings store, {
    bool restore = false,
    bool keepLocal = false,
  }) async {
    check();
    await store.load();
    final scope = SyncSelection.portableId(store.scope);
    final prefix = _prefix(scope);
    final cloud = await drive.list(prefix: prefix);
    final known = {for (final f in cloud) f.name.substring(prefix.length): f};
    final local = {for (final r in store.entries) _key(scope, r.id): r};
    for (final e in known.entries) {
      check();
      if (local.containsKey(e.key) || keepLocal) {
        completed.add(e.key);
        continue;
      }
      if (!restore && completed.contains(e.key)) continue;
      await _download(store, scope, e.key, e.value);
      completed.add(e.key);
    }
    if (restore) return;
    for (final e in local.entries) {
      check();
      final row = e.value;
      if (known.containsKey(e.key) || store.active.contains(row.id)) continue;
      final media = await store.file(row.id);
      if (!await media.exists()) continue;
      if (row.bytes < 1024 ||
          RecordingVault.plainLength(await media.length()) != row.bytes) {
        throw const SyncException(
          'A recording is incomplete. Check local storage and retry.',
        );
      }
      await _upload(store, media, row, scope, e.key);
      completed.add(e.key);
    }
  }

  Future<void> _upload(
    VideoRecordings store,
    File media,
    VideoRecording row,
    String scope,
    String key,
  ) async {
    final prefix = 'stremora_rec_data_${key}_';
    final existing = {
      for (final f in await drive.list(prefix: prefix)) f.name: f,
    };
    final parts = <String>[];
    final vault = await RecordingVault.open(media);
    for (int offset = 0; offset < row.bytes; offset += partSize) {
      check();
      if (!store.entries.contains(row)) return;
      final count = (row.bytes - offset).clamp(1, partSize);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in vault.read(
        media,
        row.bytes,
        start: offset,
        end: offset + count,
      )) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.length != count) throw const FormatException();
      final name = '$prefix$offset';
      final context = '$key:${row.bytes}:$offset';
      progress('Uploading recording · ${offset * 100 ~/ row.bytes}%');
      final prior = existing[name];
      if (prior != null) {
        // A failed publish may have left verified parts. Never trust a
        // matching filename alone when reusing them.
        final old = await crypto.openPart(
          context,
          await drive.downloadPart(prior.id),
        );
        if (sha256.convert(old) == sha256.convert(bytes)) {
          parts.add(prior.id);
          continue;
        }
      }
      final sealed = await crypto.sealPart(context, bytes);
      check();
      parts.add(await drive.uploadFile(name, sealed, {}));
    }
    check();
    if (!store.entries.contains(row)) return;
    final metadata = row.toJson()..remove('artwork');
    metadata['created'] = row.created.toUtc().toIso8601String();
    final manifest = await crypto.encrypt({
      'version': 1,
      'scope': scope,
      'recording': metadata,
      'parts': parts,
    });
    check();
    await drive.uploadFile(
      '${_prefix(scope)}$key',
      utf8.encode(manifest),
      {},
      json: true,
    );
  }

  Future<void> _download(
    VideoRecordings store,
    String scope,
    String key,
    DriveSyncFile file,
  ) async {
    final data = await crypto.decrypt(await drive.download(file));
    if (data['scope'] != scope || data['version'] != 1) {
      throw const FormatException();
    }
    final row = VideoRecording.fromJson(
      Map<String, dynamic>.from(data['recording'])..remove('artwork'),
    );
    final parts = (data['parts'] as List).cast<String>();
    if (_key(scope, row.id) != key ||
        !RegExp(r'^[0-9]+_[0-9]+$').hasMatch(row.id) ||
        row.bytes < 1024 ||
        row.durationMs < 0 ||
        parts.length != (row.bytes + partSize - 1) ~/ partSize) {
      throw const FormatException();
    }
    if (store.active.contains(row.id)) {
      throw const SyncException(
        'Recording in progress. Try again later.',
        retryable: true,
      );
    }
    final target = await store.file(row.id);
    final temp = File('${target.path}.${syncId()}.partial');
    try {
      Stream<List<int>> download() async* {
        var offset = 0;
        for (final id in parts) {
          check();
          progress('Restoring recording · ${offset * 100 ~/ row.bytes}%');
          final bytes = await crypto.openPart(
            '$key:${row.bytes}:$offset',
            await drive.downloadPart(id),
          );
          if (bytes.length != (row.bytes - offset).clamp(1, partSize)) {
            throw const FormatException();
          }
          yield bytes;
          offset += bytes.length;
        }
      }

      final vault = await RecordingVault.open(target, create: true);
      await vault.write(temp, download());
      check();
      await store.importVerified(row, temp);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
