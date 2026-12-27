import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'sync_document.dart';
import 'local_sync_adapter.dart';
import 'sync_config.dart';

enum SyncCategory {
  profiles('Profiles'),
  playlists('Playlists'),
  favorites('Favorites'),
  history('Watch history and Continue Watching'),
  settings('Application settings'),
  sports('Sports and reminders'),
  recordings('Recordings'),
  credentials('Encrypted IPTV credentials');

  final String label;
  const SyncCategory(this.label);
  static SyncCategory forSection(String section) =>
      switch (section.split(':').first) {
        'iptv_profiles' => profiles,
        'playlist' => playlists,
        'credentials' => credentials,
        'my_list' || 'live_favourite_groups' || 'radio' || 'music' => favorites,
        'watch_history' ||
        'resume_positions' ||
        'completed_episodes' ||
        'recent_live_channels' ||
        'last_live_channel' ||
        'continue_watching_hidden' => history,
        'sports_favorites_v1' || 'trailer_reminders' => sports,
        _ => settings,
      };
  static SyncCategory forRecord(String key) => forSection(jsonDecode(key)[0]);
}

class SyncSelection {
  final Set<SyncCategory> enabled;
  SyncSelection([Set<SyncCategory>? categories])
    : enabled =
          categories ??
          ({...SyncCategory.values}
            ..removeAll({SyncCategory.credentials, SyncCategory.recordings}));
  bool includes(String key) => enabled.contains(SyncCategory.forRecord(key));
  SyncDocument filter(SyncDocument source) => SyncDocument({
    for (final e in source.records.entries)
      if (includes(e.key)) e.key: e.value,
  });

  // Early builds used base64(provider,server,username) as a profile ID.
  // Never expose that identifier to another device, even in a record path.
  static String portableId(String id) {
    try {
      if (jsonDecode(utf8.decode(base64Url.decode(id))) is List) {
        return 'legacy-${sha256.convert(utf8.encode(id))}';
      }
    } catch (_) {}
    return id;
  }

  static String scoped(String key, String id) =>
      key.substring(0, key.lastIndexOf(':') + 1) + id;
  static String scope(String key) => key.split(':').last;

  static Object? clean(Object? v) {
    if (v is List) return v.map(clean).toList();
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries)
          if (!{
            'password',
            'streamUrl',
            'artwork',
            'logoUrl',
            'server',
            'username',
            'token',
          }.contains(e.key))
            e.key: clean(e.value),
      };
    }
    return v;
  }

  Map<String, Object?> export(Map<String, Object?> data) {
    final out = <String, Object?>{};
    final profiles = <Map<String, dynamic>>[];
    for (final p in data['iptv_profiles'] as List? ?? []) {
      final c = p['config'];
      final id = portableId(p['id']);
      final name = p['name'] == c['username'] || p['name'] == c['server']
          ? 'Profile'
          : p['name'];
      profiles.add({
        'id': id,
        'name': name,
        'avatar': p['avatar'],
        'avatarSet': ?p['avatarSet'],
      });
      if (enabled.contains(SyncCategory.playlists)) {
        out['playlist:$id'] = {'providerId': c['providerId'], 'profileId': id};
      }
      if (enabled.contains(SyncCategory.credentials) && c['server'] != '') {
        out['credentials:$id'] = {
          for (final k in ['providerId', 'username', 'password', 'server'])
            k: c[k],
          'profileId': id,
        };
      }
    }
    if (enabled.contains(SyncCategory.profiles) &&
        data.containsKey('iptv_profiles')) {
      out['iptv_profiles'] = profiles;
    }
    for (final e in data.entries) {
      if (e.key == 'iptv_profiles' ||
          !enabled.contains(SyncCategory.forSection(e.key))) {
        continue;
      }
      final key = e.key.contains(':')
          ? scoped(e.key, portableId(scope(e.key)))
          : e.key;
      out[key] = clean(e.value);
    }
    return out;
  }

  // Rejoin only selected fields. Local PINs and local artwork are never
  // serialized into a Drive batch. Preserve them on round trips.
  Map<String, Object?> materialize(
    SyncDocument doc,
    Map<String, Object?> before,
  ) {
    final data = SyncProjection.expand(filter(doc));
    final prior = {
      for (final p in before['iptv_profiles'] as List? ?? [])
        portableId(p['id']): p,
    };
    final output = <String, Object?>{...before};
    final profiles = <Map<String, dynamic>>[];
    final localIds = <String, String>{};
    final rows = enabled.contains(SyncCategory.profiles)
        ? data['iptv_profiles'] as List? ?? []
        : exportProfiles(before);
    // Metadata-only playlists still need a local profile shell on new devices.
    if (!enabled.contains(SyncCategory.profiles) &&
        enabled.contains(SyncCategory.playlists)) {
      for (final key in data.keys.where((k) => k.startsWith('playlist:'))) {
        final id = scope(key);
        if (!prior.containsKey(id)) {
          rows.add({
            'id': id,
            'name': 'Playlist',
            'avatar': 0,
            'avatarSet': 'photos-v1',
          });
        }
      }
    }
    for (final row in rows) {
      final id = row['id'] as String;
      final old = prior[id];
      final localId = localIds[id] = old?['id'] ?? id;
      final previous = old?['config'];
      final secret = data['credentials:$id'] as Map?;
      final provider =
          (data['playlist:$id'] as Map?)?['providerId'] ??
          previous?['providerId'] ??
          secret?['providerId'] ??
          'xtream';
      final config = secret?['providerId'] == provider
          ? secret
          : previous?['providerId'] == provider
          ? previous
          : null;
      profiles.add({
        'id': localId,
        'name':
            row['name'] == 'Profile' &&
                old?['name'] == previous?['username'] &&
                old != null
            ? old['name']
            : row['name'],
        'avatar': row['avatar'],
        'avatarSet': ?row['avatarSet'],
        'config': {
          'providerId': provider,
          'profileId': localId,
          for (final k in ['server', 'username', 'password'])
            k: config?[k] ?? '',
        },
      });
    }
    if (profiles.isNotEmpty ||
        before.containsKey('iptv_profiles') ||
        data.containsKey('iptv_profiles')) {
      output['iptv_profiles'] = profiles;
    }
    output.removeWhere(
      (key, _) =>
          key != 'iptv_profiles' &&
          enabled.contains(SyncCategory.forSection(key)),
    );
    for (final e in data.entries) {
      if (e.key == 'iptv_profiles' ||
          e.key.startsWith('credentials:') ||
          e.key.startsWith('playlist:')) {
        continue;
      }
      if (!LocalSyncAdapter.allowed(e.key)) {
        throw const SyncException('Unsupported section. Update Streamora.');
      }
      var key = e.key;
      if (key.contains(':')) {
        final id = localIds[scope(key)];
        if (id == null) continue;
        key = scoped(key, id);
      }
      dynamic value = clean(e.value);
      if (value is List && before[key] is List) {
        final old = {
          for (final item in before[key] as List)
            SyncProjection.identity(item): item,
        };
        for (final item in value.whereType<Map>()) {
          final art = old[SyncProjection.identity(item)]?['artwork'];
          if (art != null) item['artwork'] = art;
        }
      }
      output[key] = value;
    }
    for (final e in before.entries.where(
      (e) => e.key.startsWith('category_locks:'),
    )) {
      final pin = (e.value as Map)['password'];
      if (pin != null && localIds.containsValue(scope(e.key))) {
        output[e.key] = {...?output[e.key] as Map?, 'password': pin};
      }
    }
    LocalSyncAdapter.validate(output);
    return output;
  }

  List exportProfiles(Map<String, Object?> before) => <dynamic>[
    for (final p in before['iptv_profiles'] as List? ?? [])
      {...p as Map, 'id': portableId(p['id'])},
  ];
}
