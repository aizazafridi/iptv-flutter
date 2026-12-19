import '../data/locked_provider.dart';
import 'package:flutter/foundation.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'recent_items.dart';
import 'category_locks.dart';
import 'dart:async';
import 'trailer_reminders.dart';

/// Cache belongs to the connected provider, so accounts never share catalogues.
class RecentCatalogCache {
  static final _revisions = Expando<ValueNotifier<int>>();
  static ValueNotifier<int> revision(IptvProvider provider) =>
      _revisions[provider] ??= ValueNotifier(0);
  static final _ready = Expando<Map<ContentType, List<ContentItem>>>();
  static List<ContentItem>? ready(IptvProvider provider, ContentType type) =>
      _ready[provider]?[type];
  static final _cache = Expando<Map<ContentType, Future<List<ContentItem>>>>();
  static Future<List<ContentItem>>? peek(
    IptvProvider provider,
    ContentType type,
  ) => _cache[provider]?[type];
  static final _all = Expando<Map<ContentType, Future<List<ContentItem>>>>();
  static Future<List<ContentItem>>? peekAll(
    IptvProvider provider,
    ContentType type,
  ) => _all[provider]?[type];
  static Future<List<ContentItem>> loadAll(
    IptvProvider provider,
    ContentType type, {
    Duration? startupBudget,
  }) {
    final entries = _all[provider] ??= {};
    final existing = entries[type];
    if (existing != null) return existing;
    late final Future<List<ContentItem>> pending;
    return entries[type] = pending = () async {
      try {
        final items = await Future.sync(
          () => startupBudget != null && provider is StartupCatalogProvider
              ? (provider as StartupCatalogProvider).startupCatalog(
                  type,
                  startupBudget,
                )
              : provider.getAllItems(type),
        );
        if (type == ContentType.movies) {
          unawaited(
            TrailerReminders.forProvider(
              provider,
            ).checkCatalog(provider, items).catchError((Object _) {}),
          );
        }
        return items;
      } catch (_) {
        if (entries[type] == pending) entries.remove(type);
        rethrow;
      }
    }();
  }

  static void invalidate(IptvProvider provider) {
    _ready[provider]?.clear();
    _cache[provider]?.clear();
    _all[provider]?.clear();
    revision(provider).value++;
  }

  static RecentFeedProvider? _feed(IptvProvider provider) {
    final raw = provider is LockedProvider ? provider.delegate : provider;
    return raw is RecentFeedProvider ? raw as RecentFeedProvider : null;
  }

  static bool supportsRecentFeed(IptvProvider provider) =>
      _feed(provider) != null;

  static Future<List<ContentItem>> load(
    IptvProvider provider,
    ContentType type, {
    bool refresh = false,
    Duration? startupBudget,
  }) {
    final locks = provider is LockedProvider
        ? provider.locks
        : CategoryLocks.forProvider(provider);
    final entries = _cache[provider] ??= () {
      final lists = <ContentType, Future<List<ContentItem>>>{};
      locks.addListener(() {
        lists.clear();
        _ready[provider]?.clear();
        _all[provider]?.clear();
      });
      return lists;
    }();
    if (refresh) {
      _ready[provider]?.remove(type);
      entries.remove(type);
      _all[provider]?.remove(type);
      revision(provider).value++;
    }
    final existing = entries[type];
    if (existing != null) return existing;
    late final Future<List<ContentItem>> pending;
    return entries[type] = pending = () async {
      try {
        final feed = _feed(provider);
        var compact =
            feed != null &&
            type != ContentType.live &&
            peekAll(provider, type) == null;
        if (compact && type == ContentType.movies) {
          final reminders = TrailerReminders.forProvider(provider);
          await reminders.load();
          // Matching subscriptions needs the entire catalogue.
          compact = !reminders.needsAvailabilityCheck;
        }
        final List<ContentItem> titles;
        if (compact && feed != null) {
          await locks.load();
          final rows = await feed.recentFeed(
            type,
            startupBudget ?? const Duration(seconds: 40),
            locks.recentVisibility(type),
          );
          // Recheck in case restrictions changed while downloading.
          titles = await locks.visibleItems(rows, excludeConfiguredLocks: true);
        } else {
          final catalog = await loadAll(
            provider,
            type,
            startupBudget: startupBudget,
          );
          final visible = await locks.visibleItems(
            catalog,
            excludeConfiguredLocks: true,
          );
          titles = await prepareRecentTitles(visible);
        }
        if (entries[type] == pending) {
          (_ready[provider] ??= {})[type] = titles;
        }
        return titles;
      } catch (_) {
        if (entries[type] == pending) entries.remove(type);
        rethrow;
      }
    }();
  }
}
