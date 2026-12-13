import 'dart:convert';
import 'drive_sync_store.dart';
import 'local_sync_adapter.dart';
import 'sync_categories.dart';
import 'sync_config.dart';
import 'sync_crypto.dart';
import 'sync_document.dart';

/// A manifest publishes exactly one immutable change set. A partial upload
/// has no manifest and therefore never becomes a restore candidate.
class DriveJournal {
  final DriveSyncStore drive;
  final SyncCrypto cipher;
  DriveJournal(this.drive, this.cipher);
  static const manifest = 'manifest_';
  static bool published(DriveSyncFile f) =>
      !f.name.startsWith('streamora_sync_part_');

  Future<void> publish(
    String id,
    SyncDocument delta,
    Map<String, String> seen,
  ) async {
    final versions = <String, String>{};
    final files = <String, dynamic>{};
    for (final category in SyncCategory.values) {
      final part = SyncSelection({category}).filter(delta);
      if (part.records.isEmpty) continue;
      final name = 'part_${category.name}_$id';
      final fileId = await drive.upload(
        name,
        await cipher.encrypt({
          ...part.toJson(),
          'batchId': id,
          'category': category.name,
        }),
        versions,
      );
      files[category.name] = {'id': fileId, 'revision': part.revision};
    }
    await drive.upload(
      manifest + id,
      await cipher.encrypt({
        'application': 'Streamora',
        'schemaVersion': 2,
        'minimumSchemaVersion': 2,
        'batchId': id,
        'lastSync': DateTime.now().toUtc().toIso8601String(),
        'files': files,
        'encryption': {
          'cipher': 'AES-256-GCM',
          'kdf': 'PBKDF2-SHA256',
          'iterations': SyncCrypto.iterations,
          'salt': cipher.salt,
        },
      }),
      versions,
    );
    seen.addAll(versions);
  }

  Future<SyncDocument> read(
    SyncDocument cached,
    Map<String, String> seen,
    SyncSelection selection,
    Set<String> deferred,
  ) async {
    final skip = Set<String>.of(deferred);
    final files = await drive.list();
    final byId = {for (final f in files) f.id: f};
    final candidate = SyncDocument.copy(cached);
    final next = Map.of(seen);
    for (final e in seen.entries) {
      if (byId[e.key]?.version != e.value) {
        throw const SyncException(
          'A previously synced Drive file changed or disappeared. Check Drive before reconnecting.',
        );
      }
    }
    final legacy = SyncDocument();
    Future<Map<String, dynamic>> open(DriveSyncFile f) async {
      final decoded = await cipher.decrypt(await drive.download(f));
      if (decoded['application'] != 'Streamora' ||
          ![1, 2].contains(decoded['schemaVersion']) ||
          (decoded['minimumSchemaVersion'] ?? 1) > 2) {
        throw const SyncException(
          'Unsupported cloud schema. Update Streamora before syncing.',
        );
      }
      next[f.id] = f.version;
      return decoded;
    }

    for (final f in files.where(published)) {
      if (seen.containsKey(f.id) && !skip.contains(f.id)) continue;
      skip.remove(f.id);
      final match = RegExp(
        r'^streamora_sync_(manifest_)?([a-f0-9]{32})\.json$',
      ).firstMatch(f.name);
      if (match == null) {
        throw const SyncException('Unknown cloud format. Update Streamora.');
      }
      final data = await open(f);
      final batch = match[2]!;
      if (data['batchId'] != batch) throw const FormatException();
      if (match[1] == null) {
        if (data['schemaVersion'] != 1) throw const FormatException();
        legacy.merge(SyncDocument.fromJson(data));
        continue;
      }
      if (data['schemaVersion'] != 2 ||
          data['files'] is! Map ||
          DateTime.tryParse(data['lastSync']) == null) {
        throw const FormatException();
      }
      for (final e in (data['files'] as Map).entries) {
        final category = SyncCategory.values.byName(e.key);
        final part = byId[e.value['id']];
        if (part == null) {
          throw const SyncException(
            'A Drive upload is incomplete. Retry later.',
            retryable: true,
          );
        }
        if (part.name != 'streamora_sync_part_${category.name}_$batch.json') {
          throw const FormatException();
        }
        if (seen.containsKey(part.id)) continue;
        if (!selection.enabled.contains(category)) {
          skip.add(f.id);
          continue;
        }
        final payload = await open(part);
        final changes = SyncDocument.fromJson(payload);
        if (payload['batchId'] != batch ||
            payload['category'] != category.name ||
            changes.revision != e.value['revision']) {
          throw const FormatException();
        }
        for (final key in changes.records.keys) {
          final section = jsonDecode(key)[0] as String;
          if (SyncCategory.forSection(section) != category ||
              !(LocalSyncAdapter.allowed(section) ||
                  RegExp(
                    r'^(playlist|credentials):[^:]+$',
                  ).hasMatch(section))) {
            throw const FormatException();
          }
        }
        candidate.merge(changes);
      }
    }
    if (legacy.records.isNotEmpty) {
      final rows = SyncProjection.expand(legacy);
      rows.remove('browsing_mode');
      rows.removeWhere((k, _) => k.startsWith('opensubtitles_api_key:'));
      LocalSyncAdapter.validate(rows);
      final projection = SyncSelection({...SyncCategory.values}).export(rows);
      final values = SyncProjection.flatten(projection);
      final migrated = SyncDocument({
        for (final e in values.entries)
          e.key: canonical(legacy.records[e.key]?.value) == canonical(e.value)
              ? legacy.records[e.key]!
              : SyncRecord(
                  e.value,
                  legacy.revision,
                  '00000000000000000000000000000000',
                  '1970-01-01T00:00:00.000Z',
                ),
        for (final e in legacy.records.entries)
          if (e.value.value == null &&
              LocalSyncAdapter.allowed(jsonDecode(e.key)[0]))
            e.key: e.value,
      });
      candidate.merge(migrated);
    }
    SyncSelection({...SyncCategory.values}).materialize(candidate, {});
    deferred
      ..clear()
      ..addAll(skip);
    seen
      ..clear()
      ..addAll(next);
    return candidate;
  }
}
