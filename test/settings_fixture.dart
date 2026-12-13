import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/application/category_locks.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/credential_store.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'profiles_locks_test.dart' show registry, CatalogFixture;

// Exercise the actual settings repositories without running network-dependent
// dashboard artwork warmup in a widget test's simulated clock.
Session settingsSession() {
  const config = ProviderConfig(
    providerId: 'xtream',
    profileId: 'settings',
    server: 'https://example.org',
    username: 'user',
    password: 'do-not-show',
  );
  const profile = AccountProfile(
    id: 'settings',
    name: 'Alex',
    avatar: 0,
    config: config,
  );
  final provider = CatalogFixture();
  WatchHistory.attach(provider, config);
  CategoryLocks.attach(provider, CategoryLocks('settings'));
  return Session(registry(), const CredentialStore())
    ..loading = false
    ..profiles = [profile]
    ..activeProfile = profile
    ..provider = provider
    ..account = const Account('user', 'Active', null);
}
