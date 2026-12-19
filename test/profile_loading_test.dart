import 'dart:async';
import 'package:flutter/services.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/last_live_channel.dart';
import 'package:iptv_flutter/domain/iptv_provider.dart';
import 'package:iptv_flutter/presentation/continue_watching_artwork.dart';
import 'package:iptv_flutter/presentation/dashboard.dart';
import 'package:iptv_flutter/application/category_locks.dart';
import 'package:iptv_flutter/application/universal_search.dart';
import 'package:iptv_flutter/application/recent_catalog_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/application/provider_registry.dart';
import 'package:iptv_flutter/data/credential_store.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/home_screen.dart';
import 'package:iptv_flutter/presentation/profile_loading.dart';
import 'widget_test.dart' show FakeProvider;

class LoadingProvider extends FakeProvider implements EpgProvider {
  int guideRequests = 0;
  @override
  Future<List<EpgProgramme>> getEpg(ContentItem item) async {
    guideRequests++;
    return [
      EpgProgramme(
        title: 'Morning show',
        description: '',
        start: DateTime.now().subtract(const Duration(minutes: 10)),
        end: DateTime.now().add(const Duration(minutes: 10)),
      ),
    ];
  }

  int catalogRequests = 0;
  final movies = Completer<List<ContentItem>>(),
      series = Completer<List<ContentItem>>();
  @override
  Future<List<ContentItem>> getAllItems(ContentType type) {
    catalogRequests++;
    return type == ContentType.movies ? movies.future : series.future;
  }
}

void main() {
  testWidgets('dashboard waits for requests discovered as rows mount', (
    tester,
  ) async {
    final startup = DashboardStartup();
    final history = Completer<Object?>();
    final guide = Completer<Object?>();
    startup.track(history.future);
    var ready = false;
    final done = startup.finish().then((_) => ready = true);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => startup.track(guide.future),
    );
    history.complete();
    await tester.pump();
    expect(ready, isFalse);
    guide.complete();
    await tester.pump();
    await tester.pump();
    await done;
    expect(ready, isTrue);
  });

  testWidgets('unavailable dashboard services cannot hold the loading screen', (
    tester,
  ) async {
    final startup = DashboardStartup();
    final slow = Completer<Object?>();
    startup.track(slow.future);
    startup.track(Future<Object?>.error(StateError('offline')));
    var ready = false;
    final done = startup.finish().then((_) => ready = true);
    await tester.pump(const Duration(milliseconds: 1200));
    await done;
    expect(ready, isTrue);
    slow.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'a late feed cannot start another download after dashboard entry',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final provider = LoadingProvider();
      final registry = ProviderRegistry()
        ..register('fixture', 'Fixture', (_) => provider);
      final session = Session(registry, const CredentialStore())
        ..loading = false;
      addTearDown(session.dispose);
      final pending = session.connect(
        const ProviderConfig(
          providerId: 'fixture',
          profileId: 'late',
          server: 'https://example.com',
          username: 'late',
          password: 'test',
        ),
      );
      await tester.pump();
      expect(provider.catalogRequests, 1);
      await tester.pump(const Duration(seconds: 16));
      await pending;
      expect(session.contentPrepared, isTrue);
      provider.movies.complete([]);
      await tester.pump();
      expect(provider.catalogRequests, 1);
      provider.series.complete([]);
      await RecentCatalogCache.load(session.provider!, ContentType.series);
      expect(provider.catalogRequests, 2);
    },
  );

  testWidgets(
    'search uses prepared recents and respects changed restrictions',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final provider = FakeProvider();
      final movies = await RecentCatalogCache.load(
        provider,
        ContentType.movies,
      );
      final search = UniversalSearchController(provider)
        ..reload(cachedOnly: true);
      await tester.pump();
      expect(search.recent.first.id, '88');
      expect(search.indexes, isEmpty);
      expect(provider.catalogCalls, 1);
      search.dispose();
      await CategoryLocks.forProvider(
        provider,
      ).setTitleHidden(movies.first, true);
      expect(RecentCatalogCache.ready(provider, ContentType.movies), isNull);
      expect(
        (await RecentCatalogCache.load(provider, ContentType.movies)).single.id,
        '42',
      );
    },
  );

  testWidgets(
    'profile prepares both recent lists before revealing the dashboard',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({});
      final provider = LoadingProvider();
      final registry = ProviderRegistry()
        ..register('fixture', 'Fixture', (_) => provider);
      final session = Session(registry, const CredentialStore())
        ..loading = false;
      session.profiles = [
        for (final name in ['Alex', 'Sam'])
          AccountProfile(
            id: name,
            name: name,
            avatar: 0,
            config: ProviderConfig(
              providerId: 'fixture',
              profileId: name,
              server: 'https://example.com',
              username: name,
              password: 'test',
            ),
          ),
      ];
      await LastLiveChannel('Sam').save(
        const ContentItem(
          id: 'channel',
          name: 'News',
          type: ContentType.live,
          categoryId: '7',
        ),
      );
      await WatchHistory('Sam').save(
        WatchEntry(
          const ContentItem(
            id: 'movie',
            name: 'A saved movie',
            type: ContentType.movies,
            categoryId: '8',
          ),
          null,
          const Duration(minutes: 2),
          const Duration(minutes: 90),
          DateTime.now(),
        ),
      );
      final appearance = AppAppearance();
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(session: session, appearance: appearance),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sam'));
      await tester.pump();
      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(provider.catalogRequests, 1);
      expect(session.contentPrepared, isFalse);
      expect(find.byType(ProfileLoading), findsOneWidget);
      final dashboard = tester.state(find.byType(StreamoraDashboard));
      final artwork = tester.state(find.byType(ContinueWatchingArtwork));
      expect(find.text('Morning show'), findsNWidgets(2));
      final requestsBeforeReveal = provider.guideRequests;
      expect(requestsBeforeReveal, 1);
      expect(find.text('Movies').hitTestable(), findsNothing);
      expect(
        Focus.of(tester.element(find.text('Home'))).canRequestFocus,
        isFalse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('dashboard nav Live TV'),
      );
      final connected = session.provider!;
      final movieRows = RecentCatalogCache.load(connected, ContentType.movies);
      provider.movies.complete([
        ContentItem(
          id: '1',
          name: 'Older',
          type: ContentType.movies,
          addedAt: DateTime.utc(2024),
        ),
        ContentItem(
          id: '2',
          name: 'Newer',
          type: ContentType.movies,
          addedAt: DateTime.utc(2026),
        ),
      ]);
      await tester.pump();
      expect(provider.catalogRequests, 2);
      expect(session.contentPrepared, isFalse);
      expect(
        RecentCatalogCache.ready(connected, ContentType.movies)!.first.id,
        '2',
      );
      provider.series.complete([
        ContentItem(
          id: '3',
          name: 'Series',
          type: ContentType.series,
          addedAt: DateTime.utc(2025),
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        RecentCatalogCache.ready(connected, ContentType.series)!.single.id,
        '3',
      );
      expect(
        RecentCatalogCache.load(connected, ContentType.movies),
        same(movieRows),
      );
      expect(provider.catalogRequests, 2);
      expect(session.contentPrepared, isTrue);
      expect(find.byType(ProfileLoading), findsNothing);
      expect(session.activeProfile!.name, 'Sam');
      await tester.pump();
      expect(tester.state(find.byType(StreamoraDashboard)), same(dashboard));
      expect(tester.state(find.byType(ContinueWatchingArtwork)), same(artwork));
      expect(provider.guideRequests, requestsBeforeReveal);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard nav Home',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard nav Live TV',
      );
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      appearance.dispose();
    },
  );

  testWidgets('failed feeds release their cache after the startup deadline', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final provider = LoadingProvider();
    final registry = ProviderRegistry()
      ..register('fixture', 'Fixture', (_) => provider);
    final session = Session(registry, const CredentialStore());
    final login = session.connect(
      const ProviderConfig(
        providerId: 'fixture',
        server: 'https://example.com',
        username: 'Alex',
        password: 'test',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    expect(session.contentPrepared, isTrue);
    await login;
    provider.movies.completeError(StateError('offline'));
    await tester.pump();
    expect(provider.catalogRequests, 1);
    expect(
      RecentCatalogCache.peek(session.provider!, ContentType.movies),
      isNull,
    );
    expect(
      RecentCatalogCache.peek(session.provider!, ContentType.series),
      isNull,
    );
    expect(session.loadingProgress, 1);
    session.dispose();
  });
}
