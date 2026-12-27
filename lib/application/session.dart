import 'dart:async';
import 'trailer_reminders.dart';
import 'browsing_mode.dart';
import 'profile_artwork_warmup.dart';
import 'my_list.dart';
import 'category_locks.dart';
import 'recent_catalog_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../data/credential_store.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'provider_registry.dart';
import 'watch_history.dart';
import 'appearance.dart';

class Session extends ChangeNotifier {
  final ProviderRegistry registry;
  final CredentialStore store;
  AppAppearance? appearance;
  Session(this.registry, this.store, {this.appearance});
  IptvProvider? provider;
  Account? account;
  AccountProfile? activeProfile;
  List<AccountProfile> profiles = [];
  bool loading = true;
  double? loadingProgress;
  bool profileLoaded = false;
  bool historyLoaded = false;
  bool contentPrepared = false;
  String loadingMessage = 'Loading';
  String? error;
  ProviderConfig? lastConfig;
  bool _disposed = false;
  bool _connecting = false;
  bool showProfileSelectionOnStartup = true;
  String? lastProfileId;
  Future<void> setShowProfileSelection(bool value) async {
    await store.storage.write(
      key: 'show_profile_selection',
      value: value.toString(),
    );
    showProfileSelectionOnStartup = value;
    _notify();
  }

  Future<void> reloadSyncedData(Set<String> keys) async {
    if (_disposed) return;
    var replaced = false;
    if (keys.contains('iptv_profiles')) {
      profiles = await store.loadProfiles() ?? [];
      final current = activeProfile;
      if (current != null) {
        final restored = profiles.where((p) => p.id == current.id).firstOrNull;
        // A provider and its history are bound to the original profile.
        // Never attach another profile's progress by matching display names.
        replaced =
            restored == null ||
            !mapEquals(current.config.toJson(), restored.config.toJson());
        if (!replaced) activeProfile = restored;
      }
    }
    if (keys.contains('show_profile_selection')) {
      showProfileSelectionOnStartup =
          await store.storage.read(key: 'show_profile_selection') != 'false';
    }
    if (replaced && !_disposed) await signOut();
    await registry.refreshSyncedHistory(keys);
    if (_disposed) return;
    final active = provider;
    final id = activeProfile?.id;
    if (active != null && id != null) {
      bool changed(String section) => keys.contains('$section:$id');
      if (changed('appearance') ||
          changed('app_background') ||
          changed('app_card_views')) {
        await appearance?.activate(id);
      }
      if (changed('category_locks')) {
        await CategoryLocks.forProvider(active).reload();
      }
      if (changed('my_list') || changed('live_favourite_groups')) {
        await MyList.forProvider(active).reload();
      }
      if (changed('trailer_reminders')) {
        await TrailerReminders.forProvider(active).reload();
      }
    }
    _notify();
  }

  Future<void> initialize() async {
    try {
      showProfileSelectionOnStartup =
          await store.storage.read(key: 'show_profile_selection') != 'false';
      lastProfileId = await store.storage.read(key: 'last_selected_profile');
      final saved = await store.loadProfiles();
      if (_disposed) return;
      if (saved != null) {
        profiles = saved;
      } else {
        final legacy = await store.load();
        if (_disposed) return;
        if (legacy != null) {
          final id = WatchHistory.scopeFor(legacy);
          final config = _profileConfig(legacy, id);
          profiles = [
            AccountProfile(
              id: id,
              name: legacy.username,
              avatar: 0,
              config: config,
            ),
          ];
          await store.saveProfiles(profiles);
          for (final key in [
            'app_background',
            'app_card_views',
            'opensubtitles_api_key',
            'subtitle_appearance',
          ]) {
            if (await store.storage.read(key: '$key:$id') == null) {
              final saved = await store.storage.read(key: key);
              if (saved != null) {
                await store.storage.write(key: '$key:$id', value: saved);
              }
            }
          }
        }
        if (legacy != null) await store.clear();
      }
    } catch (_) {
      error = 'Could not read saved accounts. Please retry.';
    }
    loading = false;
    if (!showProfileSelectionOnStartup && profiles.isNotEmpty) {
      final previous =
          profiles.where((p) => p.id == lastProfileId).firstOrNull ??
          profiles.first;
      final locks = CategoryLocks(previous.id);
      await locks.load();
      if (previous.config.server.isNotEmpty &&
          !locks.profilePinRequired &&
          (!locks.kidsProfile || locks.hasPassword)) {
        await selectProfile(previous);
        return;
      }
    }
    _notify();
  }

  ProviderConfig _profileConfig(ProviderConfig config, String id) =>
      ProviderConfig(
        providerId: config.providerId,
        server: config.server,
        username: config.username,
        password: config.password,
        profileId: id,
      );

  Future<void> selectProfile(AccountProfile profile) =>
      connect(profile.config, remember: false);
  Future<void> connect(
    ProviderConfig config, {
    bool remember = true,
    String? name,
    int avatar = 0,
    Future<void> Function(CategoryLocks)? configureProfile,
  }) async {
    if (_connecting || (loading && provider != null)) return;
    final existing = profiles
        .where((profile) => profile.id == config.profileId)
        .firstOrNull;
    if (existing == null && profiles.length >= 5) {
      error =
          'You can save up to five accounts. Remove an account to add another.';
      loading = false;
      _notify();
      return;
    }
    _connecting = true;
    loading = true;
    loadingProgress = 0;
    profileLoaded = historyLoaded = contentPrepared = false;
    loadingMessage = 'Loading';
    error = null;
    _notify();
    final id = existing?.id ?? config.profileId ?? const Uuid().v4();
    final configured = _profileConfig(config, id);
    lastConfig = configured;
    IptvProvider? candidate;
    try {
      candidate = registry.create(configured);
      if (configureProfile != null) {
        await configureProfile(CategoryLocks.forProvider(candidate));
      }
      final result = await candidate.connect();
      loadingProgress = 0.15;
      _notify();
      if (_disposed) {
        candidate.dispose();
        return;
      }
      final profile =
          existing ??
          AccountProfile(
            id: id,
            name: name?.trim().isNotEmpty == true
                ? name!.trim()
                : config.username,
            avatar: avatar.clamp(0, profileAvatarCount - 1),
            config: configured,
          );
      if (existing == null) {
        await store.saveProfiles([...profiles, profile]);
        profiles = [...profiles, profile];
      }
      if (_disposed) {
        candidate.dispose();
        return;
      }
      await appearance?.activate(id);
      if (_disposed) {
        candidate.dispose();
        return;
      }
      provider?.dispose();
      provider = candidate;
      account = result;
      activeProfile = profile;
      lastProfileId = profile.id;
      await store.storage.write(
        key: 'last_selected_profile',
        value: profile.id,
      );
      profileLoaded = true;
      loadingProgress = 0.3;
      _notify();
      await WatchHistory.forProvider(candidate).entries();
      historyLoaded = true;
      _notify();
      await Future.wait([
        _prepareRecent(candidate),
        if (!BrowsingModeSettings.instance.lite) _preparePreviews(candidate),
      ]);
      if (_disposed) return;
      contentPrepared = true;
      loadingProgress = 1;
      _notify();
    } on ProviderException catch (exception) {
      candidate?.dispose();
      error = exception.message;
    } catch (_) {
      candidate?.dispose();
      error = 'Could not connect or securely save the account. Please retry.';
    } finally {
      _connecting = false;
    }
    loading = false;
    _notify();
  }

  Future<void> _prepareRecent(IptvProvider connected) async {
    // One shared deadline. A late movie feed must never start a second
    // catalogue download once the dashboard is accepting input.
    const budget = Duration(seconds: 15);
    // Bounded streaming feeds can share the same window without holding
    // two full libraries in memory or starving Series behind Movies.
    if (RecentCatalogCache.supportsRecentFeed(connected)) {
      await Future.wait([
        for (final type in [ContentType.movies, ContentType.series])
          if (connected.supportedTypes.contains(type))
            RecentCatalogCache.load(
              connected,
              type,
              startupBudget: budget,
            ).timeout(budget).then<void>((_) {}, onError: (Object _) {}),
      ]);
      return;
    }
    final clock = Stopwatch()..start();
    for (final type in [ContentType.movies, ContentType.series]) {
      if (_disposed || provider != connected) return;
      if (!connected.supportedTypes.contains(type)) continue;
      final remaining = budget - clock.elapsed;
      if (remaining <= Duration.zero) return;
      try {
        await RecentCatalogCache.load(
          connected,
          type,
          startupBudget: remaining,
        ).timeout(remaining);
      } on TimeoutException {
        return;
      } catch (_) {
        // A failed feed can retry from its own row without blocking login.
      }
      if (_disposed || provider != connected) return;
      if (contentPrepared) continue;
      loadingProgress = type == ContentType.movies ? .65 : .95;
      _notify();
    }
  }

  Future<void> _preparePreviews(IptvProvider connected) async {
    const budget = Duration(seconds: 2);
    final elapsed = Stopwatch()..start();
    var active = true;
    bool ready() => active && !_disposed && elapsed.elapsed < budget;
    final locks = CategoryLocks.forProvider(connected);

    Future<void> posters(ContentType type) async {
      final watching = await WatchHistory.forProvider(connected).items(type);
      if (!ready()) return;
      final saved = await MyList.forProvider(connected).items(type);
      if (!ready()) return;
      final recent = RecentCatalogCache.ready(connected, type);
      final batch = <String, ContentItem>{};
      for (final item in watching.followedBy(saved).followedBy(recent ?? [])) {
        // Unknown categories can require a full catalog lookup to check locks.
        if (item.categoryId == null &&
            (locks.hasLocks(type) ||
                locks.hasHidden(type) ||
                locks.kidsProfile)) {
          continue;
        }
        final allowed = await locks.visibleItems([
          item,
        ], excludeConfiguredLocks: true);
        if (!ready()) return;
        if (allowed.isNotEmpty) batch.putIfAbsent(item.id, () => item);
        if (batch.length == 8) break;
      }
      if (ready()) {
        await warmProfileArtwork(
          batch.values,
          budget: budget - elapsed.elapsed,
        );
      }
    }

    Future<void> prepare() async {
      await locks.load();
      if (!ready()) return;
      await Future.wait([
        for (final type in [ContentType.movies, ContentType.series])
          if (connected.supportedTypes.contains(type)) posters(type),
        if (!locks.kidsProfile)
          warmTrailerArtwork(budget: budget - elapsed.elapsed),
      ]);
    }

    try {
      await prepare().timeout(budget);
    } catch (_) {
      // Preview failures must not prevent opening the selected profile.
    } finally {
      active = false;
    }
  }

  /// Save edits under the same profile ID, preserving all account preferences.
  /// Validate changed credentials before replacing the working connection.
  Future<bool> updateCurrentProfile(
    ProviderConfig config, {
    required String name,
    required int avatar,
    String? profileId,
    Future<void> Function(CategoryLocks)? configureProfile,
  }) async {
    final original = profileId == null
        ? activeProfile
        : profiles.where((p) => p.id == profileId).firstOrNull;
    final editingActive = original != null && activeProfile?.id == original.id;
    if (original == null || loading) return false;
    if (name.trim().isEmpty) {
      error = 'Enter an account name.';
      _notify();
      return false;
    }
    loading = true;
    error = null;
    _notify();
    IptvProvider? candidate;
    try {
      final configured = _profileConfig(config, original.id);
      final old = original.config;
      final changed =
          old.providerId != configured.providerId ||
          old.server != configured.server ||
          old.username != configured.username ||
          old.password != configured.password;
      Account? result;
      if (changed && editingActive) {
        candidate = registry.create(configured);
        if (configureProfile != null) {
          await configureProfile(CategoryLocks.forProvider(candidate));
        }
        result = await candidate.connect();
      } else if (configureProfile != null) {
        await configureProfile(
          editingActive && provider != null
              ? CategoryLocks.forProvider(provider!)
              : CategoryLocks(original.id),
        );
      }
      if (_disposed) {
        candidate?.dispose();
        return false;
      }
      final updated = AccountProfile(
        id: original.id,
        name: name.trim(),
        avatar: avatar.clamp(0, profileAvatarCount - 1),
        config: configured,
      );
      final saved = profiles
          .map((p) => p.id == original.id ? updated : p)
          .toList();
      await store.saveProfiles(saved);
      if (_disposed) {
        candidate?.dispose();
        return false;
      }
      profiles = saved;
      if (editingActive) activeProfile = updated;
      if (editingActive || activeProfile == null) lastConfig = configured;
      if (candidate != null) {
        provider?.dispose();
        provider = candidate;
        account = result;
      }
      return true;
    } on ProviderException catch (exception) {
      candidate?.dispose();
      error = exception.message;
      return false;
    } catch (_) {
      candidate?.dispose();
      error = 'Could not save account changes. Please retry.';
      return false;
    } finally {
      loading = false;
      _notify();
    }
  }

  Future<void> removeProfile(AccountProfile profile) async {
    final remaining = profiles
        .where((entry) => entry.id != profile.id)
        .toList();
    try {
      final scope = WatchHistory.scopeFor(profile.config);
      await store.storage.delete(key: 'live_favourite_groups:$scope');
      await store.storage.delete(key: 'my_list:$scope');
      await store.saveProfiles(remaining);
      profiles = remaining;
      error = null;
      if (activeProfile?.id == profile.id) await signOut();
    } catch (_) {
      error = 'Could not remove this account. Please retry.';
    }
    _notify();
  }

  Future<void> signOut() async {
    provider?.dispose();
    provider = null;
    account = null;
    activeProfile = null;
    lastConfig = null;
    error = null;
    await appearance?.activate(null);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    provider?.dispose();
    super.dispose();
  }
}
