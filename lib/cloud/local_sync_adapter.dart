import '../application/theme_preferences.dart';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../domain/models.dart';
import '../application/watch_history.dart';
import '../data/app_storage.dart';
import 'sync_config.dart';
import 'sync_document.dart';

/// Explicit allowlist: tokens, catalogues, caches, recording paths and hardware
/// playback overrides can never enter the cloud document through this adapter.
class LocalSyncAdapter {
  final FlutterSecureStorage storage;
  LocalSyncAdapter(this.storage);
  Set<String> changedKeys = {};
  static const scalarKeys = {'show_profile_selection'};
  static const scalarSections = {'app_background'};
  static const jsonSections = {
    'my_list',
    'recent_live_channels',
    'last_live_channel',
    'continue_watching_hidden',
    'subtitle_choice:live-cc',
    'live_favourite_groups',
    'watch_history',
    'resume_positions',
    'completed_episodes',
    'radio',
    'music',
    'sports_favorites_v1',
    'category_locks',
    'appearance',
    'app_card_views',
    'subtitle_appearance',
    'trailer_reminders',
    'playback_settings',
  };
  static const portablePlayback = {'autoplayNext', 'seek', 'rate'};
  static bool allowed(String key) =>
      key == 'iptv_profiles' ||
      RegExp(r'^subtitle_choice:live-cc:[^:]+$').hasMatch(key) ||
      scalarKeys.contains(key) ||
      (key.indexOf(':') > 0 &&
          key.indexOf(':') == key.lastIndexOf(':') &&
          !key.endsWith(':') &&
          {...scalarSections, ...jsonSections}.contains(key.split(':').first));
  static bool scalar(String key) =>
      scalarKeys.contains(key) || scalarSections.contains(key.split(':').first);
  int _revision = -1;
  Map<String, Object?>? _snapshot;
  // Reuse only within a sync cycle. Every participating repository write
  // advances the gate revision, including membership transaction markers.
  Future<Map<String, Object?>> read({bool fresh = true}) =>
      LocalStorageGate.exclusive(() async {
        if (!fresh &&
            _revision == LocalStorageGate.revision &&
            _snapshot != null) {
          return _snapshot!;
        }
        final result = await _read();
        _revision = LocalStorageGate.revision;
        return _snapshot = result;
      });
  Future<Map<String, Object?>> _read() async {
    final all = <String, String>{};
    final profileData = await storage.read(key: 'iptv_profiles');
    if (profileData != null) all['iptv_profiles'] = profileData;
    for (final profile in jsonDecode(profileData ?? '[]') as List) {
      final id = profile['id'] as String;
      if (await storage.read(key: 'live_membership_transaction:$id') != null) {
        throw const SyncException(
          'A favorites update is still finishing. Sync will retry.',
          retryable: true,
        );
      }
      await Future.wait(
        {...scalarSections, ...jsonSections}.map((section) async {
          final key = '$section:$id';
          final value = await storage.read(key: key);
          if (value != null) all[key] = value;
        }),
      );
    }
    for (final key in scalarKeys) {
      final value = await storage.read(key: key);
      if (value != null) all[key] = value;
    }
    final result = <String, Object?>{};
    final profiles = jsonDecode(all['iptv_profiles'] ?? '[]') as List;
    final ids = profiles.map((p) => (p as Map)['id']).toSet();
    for (final entry in all.entries) {
      if (!allowed(entry.key)) continue;
      if (entry.key.contains(':') &&
          !ids.contains(entry.key.substring(entry.key.lastIndexOf(':') + 1))) {
        continue;
      }
      if (entry.key.startsWith('appearance:')) {
        try {
          result[entry.key] = ThemePreferences.decode(
            jsonDecode(entry.value),
          ).toJson();
        } on FormatException {
          result[entry.key] = const ThemePreferences().toJson();
        }
        continue;
      }
      result[entry.key] = scalar(entry.key)
          ? entry.value
          : jsonDecode(entry.value);
      if (entry.key.startsWith('trailer_reminders:') &&
          result[entry.key] is List) {
        result[entry.key] = {'items': result[entry.key]};
      }
      if (entry.key.startsWith('playback_settings:')) {
        final values = result[entry.key] as Map;
        final portable = {
          for (final field in portablePlayback)
            if (values.containsKey(field)) field: values[field],
        };
        if (portable.isEmpty) {
          result.remove(entry.key);
        } else {
          result[entry.key] = portable;
        }
      }
    }
    validate(result);
    return result;
  }

  static void validate(Map<String, Object?> data) {
    try {
      var count = 0;
      void check(Object? v, int depth, [String field = '']) {
        if (++count > 150000 || depth > 16) throw const FormatException();
        if (v is String) {
          if (v.length > 32768 || v.contains('\u0000')) {
            throw const FormatException();
          }
          if (v.isNotEmpty &&
              {
                'server',
                'artwork',
                'url',
                'url_resolved',
                'homepage',
                'favicon',
                'logoUrl',
                'streamUrl',
              }.contains(field)) {
            final uri = Uri.tryParse(v);
            if (uri == null ||
                !['http', 'https'].contains(uri.scheme) ||
                uri.host.isEmpty) {
              throw const FormatException();
            }
          }
        } else if (v is List) {
          if (v.length > 10000) throw const FormatException();
          for (final item in v) {
            check(item, depth + 1);
          }
        } else if (v is Map) {
          for (final e in v.entries) {
            if (e.key is! String || (e.key as String).length > 4096) {
              throw const FormatException();
            }
            check(e.value, depth + 1, e.key);
          }
        } else if (v != null && v is! bool && v is! num) {
          throw const FormatException();
        }
      }

      check(data, 0);
      final profiles = data['iptv_profiles'] as List? ?? [];
      if (profiles.length > 5) {
        throw const SyncException(
          'Merging would exceed the five-profile limit. No local data was replaced.',
        );
      }
      final ids = <String>{};
      for (final row in profiles) {
        if (row is! Map ||
            row['id'] is! String ||
            row['name'] is! String ||
            row['avatar'] is! int ||
            row['config'] is! Map) {
          throw const FormatException();
        }
        for (final field in [
          'server',
          'username',
          'password',
          'providerId',
          'profileId',
        ]) {
          if (row['config'][field] is! String) throw const FormatException();
        }
        final profile = AccountProfile.fromJson(Map<String, dynamic>.from(row));
        if (profile.id.isEmpty ||
            profile.id.contains(':') ||
            profile.id.length > 2048 ||
            !ids.add(profile.id) ||
            profile.config.profileId != profile.id ||
            !{
              'm3u',
              'xtream',
              'starshare',
            }.contains(profile.config.providerId) ||
            profile.avatar < 0 ||
            profile.avatar >= profileAvatarCount) {
          throw const FormatException();
        }
      }
      for (final e in data.entries) {
        if (!allowed(e.key)) throw const FormatException();
        if (scalar(e.key)) {
          if (e.value is! String) throw const FormatException();
          continue;
        }
        if (e.key == 'iptv_profiles') continue;
        final kind = e.key.split(':').first;
        void strings(Object? value) {
          if (value is! List || value.any((v) => v is! String)) {
            throw const FormatException();
          }
        }

        void stringMap(Object? value) {
          if (value is! Map || value.values.any((v) => v is! String)) {
            throw const FormatException();
          }
        }

        if (kind == 'continue_watching_hidden') {
          strings(e.value);
          continue;
        }
        if (kind == 'recent_live_channels' || kind == 'last_live_channel') {
          for (final item
              in kind == 'recent_live_channels' ? e.value as List : [e.value]) {
            if (item is! Map ||
                item['id'] is! String ||
                item['name'] is! String) {
              throw const FormatException();
            }
          }
          continue;
        }
        if (kind == 'live_favourite_groups') {
          final value = e.value as Map;
          final groups = value['groups'] as List;
          if (groups.length > 200) throw const FormatException();
          for (final group in groups) {
            if (group['id'] is! String || group['name'] is! String) {
              throw const FormatException();
            }
            strings(group['channels']);
          }
          for (final order in (value['orders'] as Map? ?? {}).values) {
            strings(order);
          }
          if ((value['general'] as Map? ?? {}).values.any((v) => v is! bool)) {
            throw const FormatException();
          }
        }
        if (kind == 'trailer_reminders') {
          final value = e.value as Map;
          for (final item in value['items'] as List) {
            if (item['id'] is! int || item['title'] is! String) {
              throw const FormatException();
            }
          }
          for (final notice in value['notices'] as List? ?? []) {
            if (notice['event'] is! String ||
                notice['movie'] is! Map ||
                notice['read'] is! bool) {
              throw const FormatException();
            }
          }
        }
        if (kind == 'category_locks') {
          final value = e.value as Map;
          if (value['password'] != null && value['password'] is! String) {
            throw const FormatException();
          }
          for (final field in ['kidsProfile', 'profilePinRequired']) {
            if (value[field] != null && value[field] is! bool) {
              throw const FormatException();
            }
          }
          for (final field in [
            'allowedKidsCategories',
            'categories',
            'titles',
            'hidden',
            'hiddenTitles',
          ]) {
            if (value[field] != null) strings(value[field]);
          }
        }
        if (kind == 'sports_favorites_v1') {
          final value = e.value as Map;
          stringMap(value['teams'] ?? {});
          stringMap(value['leagues'] ?? {});
        }
        if (kind == 'music' || kind == 'radio') {
          final value = e.value as Map;
          for (final field in ['favorites', 'recent']) {
            for (final row in value[field] as List? ?? []) {
              if (row is! Map ||
                  row[kind == 'music' ? 'id' : 'stationuuid'] is! String) {
                throw const FormatException();
              }
              if (kind == 'music' &&
                  row['snippet'] != null &&
                  row['snippet'] is! Map) {
                throw const FormatException();
              }
            }
          }
          if (kind == 'music') {
            stringMap(value['channels'] ?? {});
            if (value['region'] != null &&
                !['CA', 'US', 'PK', 'IN', 'GB'].contains(value['region'])) {
              throw const FormatException();
            }
          } else if (value['category'] != null &&
              value['category'] is! String) {
            throw const FormatException();
          }
        }
        if (kind == 'playback_settings') {
          final values = e.value as Map;
          if (values.keys.any((k) => !portablePlayback.contains(k)) ||
              (values.containsKey('autoplayNext') &&
                  values['autoplayNext'] is! bool) ||
              (values.containsKey('seek') &&
                  ![10, 20, 30, 60, 120, 180].contains(values['seek'])) ||
              (values.containsKey('rate') &&
                  (values['rate'] is! num ||
                      values['rate'] < .25 ||
                      values['rate'] > 4))) {
            throw const FormatException();
          }
        }
        if ([
          'my_list',
          'watch_history',
          'resume_positions',
          'completed_episodes',
          'app_card_views',
        ].contains(kind)) {
          final list = e.value as List;
          for (final row in list) {
            if (kind == 'app_card_views') {
              ContentType.values.byName(row as String);
              continue;
            }
            if (kind != 'my_list') {
              final entry = WatchEntry.fromJson(Map<String, dynamic>.from(row));
              if (entry.position.isNegative || entry.duration.isNegative) {
                throw const FormatException();
              }
            } else {
              if (row['id'] is! String || row['name'] is! String) {
                throw const FormatException();
              }
              ContentType.values.byName(row['type']);
            }
          }
        } else if (e.value is! Map) {
          throw const FormatException();
        }
      }
    } on SyncException {
      rethrow;
    } catch (_) {
      throw const SyncException(
        'The backup contains invalid or unsupported configuration. Nothing was restored.',
      );
    }
  }

  static const recoveryKey = 'cloud_sync_recovery_v1';
  static const transactionKey = 'cloud_sync_restore_transaction_v1';
  Future<void> recover() async {
    final raw = await storage.read(key: transactionKey);
    if (raw == null) return;
    _snapshot = null;
    final previous = Map<String, dynamic>.from(jsonDecode(raw));
    if (previous.containsKey('_commit')) {
      final marker = previous.remove('_commit');
      final state = await storage.read(key: 'cloud_sync_state_v1');
      if (state != null && jsonDecode(state)['transaction'] == marker) {
        await storage.delete(key: transactionKey);
        return;
      }
    }
    for (final e in previous.entries) {
      if (!allowed(e.key) && e.key != 'browsing_mode') {
        throw const SyncException('Local recovery data is invalid.');
      }
      if (e.value == null) {
        await storage.delete(key: e.key);
      } else {
        await storage.write(key: e.key, value: e.value as String);
      }
    }
    await storage.delete(key: transactionKey);
  }

  Future<bool> apply(
    Map<String, Object?> next,
    Map<String, Object?> expected, {
    bool snapshot = false,
    String? transaction,
    Future<void> Function()? commit,
  }) => LocalStorageGate.exclusive(() async {
    validate(next);
    if ((!identical(_snapshot, expected) ||
            _revision != LocalStorageGate.revision) &&
        canonical(await _read()) != canonical(expected)) {
      throw const SyncException(
        'Local data changed while syncing. Retry to merge the new changes.',
        retryable: true,
      );
    }
    final keys = {...expected.keys, ...next.keys};
    final changed = keys
        .where((k) => canonical(expected[k]) != canonical(next[k]))
        .toList();
    changedKeys = changed.toSet();
    if (changed.isEmpty) {
      await commit?.call();
      return false;
    }
    final before = <String, String?>{};
    for (final key in changed) {
      before[key] = await storage.read(key: key);
    }
    if (snapshot) {
      await storage.write(key: recoveryKey, value: jsonEncode(expected));
    }
    _snapshot = null;
    await storage.write(
      key: transactionKey,
      value: jsonEncode({...before, '_commit': ?transaction}),
    );
    try {
      for (final key in changed) {
        if (key.startsWith('playback_settings:')) {
          final existing = Map<String, dynamic>.from(
            jsonDecode(before[key] ?? '{}'),
          );
          existing.removeWhere((k, _) => portablePlayback.contains(k));
          if (next[key] is Map) {
            existing.addAll(Map<String, dynamic>.from(next[key] as Map));
          }
          await storage.write(key: key, value: jsonEncode(existing));
          continue;
        }
        if (!next.containsKey(key)) {
          await storage.delete(key: key);
        } else {
          await storage.write(
            key: key,
            value: key.startsWith('appearance:')
                ? jsonEncode(ThemePreferences.decode(next[key]).toJson())
                : scalar(key)
                ? next[key] as String
                : jsonEncode(next[key]),
          );
        }
      }
      await commit?.call();
      await storage.delete(key: transactionKey);
      return true;
    } catch (_) {
      await recover();
      rethrow;
    }
  });
}
