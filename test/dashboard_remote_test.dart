import 'package:iptv_flutter/presentation/series_catalog_screen.dart';
import 'package:iptv_flutter/data/last_live_channel.dart';
import 'package:flutter/material.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/application/provider_registry.dart';
import 'package:iptv_flutter/data/credential_store.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/home_screen.dart';
import 'tv_guide_screen_test.dart' show GuideProvider;

void main() {
  testWidgets('Remote can reach history after an episode moves to the front', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    FlutterSecureStorage.setMockInitialValues({});
    final provider = GuideProvider();
    final history = WatchHistory.forProvider(provider);
    const series = ContentItem(
      id: 'show',
      name: 'Returning show',
      type: ContentType.series,
    );
    const movie = ContentItem(
      id: 'film',
      name: 'Recent film',
      type: ContentType.movies,
    );
    Future<void> save(ContentItem item, int minute) async {
      await history.save(
        WatchEntry(
          item,
          item == series
              ? const Episode(
                  id: 'ep',
                  title: 'Pilot',
                  season: 1,
                  number: 1,
                  extension: 'mp4',
                )
              : null,
          Duration(minutes: minute),
          const Duration(minutes: 50),
          DateTime(2026, 1, 1, 0, minute),
        ),
      );
    }

    await save(series, 3);
    await save(movie, 4);
    final session = Session(ProviderRegistry(), const CredentialStore())
      ..provider = provider
      ..account = const Account('demo', 'Active', null)
      ..loading = false;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(session: session, appearance: AppAppearance()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    bool focused(ContentItem item) =>
        Focus.of(tester.element(find.text(item.name))).hasFocus;
    await tester.tap(find.text('Series'));
    await tester.pumpAndSettle();
    await save(series, 5);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowDown);
    expect(
      focused(series),
      isTrue,
      reason: FocusManager.instance.primaryFocus.toString(),
    );
    await press(LogicalKeyboardKey.arrowRight);
    expect(focused(movie), isTrue);
    // Simulate returning from a player route after a history reorder.
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: SizedBox())),
    );
    await tester.pumpAndSettle();
    await save(movie, 6);
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(focused(movie), isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focused(movie), isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    expect(focused(series), isTrue);
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: SizedBox())),
    );
    await tester.pumpAndSettle();
    await save(series, 7);
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(focused(series), isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focused(series), isTrue);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
  testWidgets('Back from Music Videos reuses Home without recreating Movies', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    FlutterSecureStorage.setMockInitialValues({});
    final session = Session(ProviderRegistry(), const CredentialStore())
      ..provider = GuideProvider()
      ..account = const Account('demo', 'Active', null)
      ..loading = false;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(session: session, appearance: AppAppearance()),
      ),
    );
    await tester.pumpAndSettle();
    final home = find.byKey(const PageStorageKey('dashboard-scroll'));
    final original = tester.element(home);
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    expect(find.byType(SeriesCatalogScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Music Videos'));
    await tester.pumpAndSettle();
    expect(home, findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.element(home), same(original));
    expect(find.byType(SeriesCatalogScreen, skipOffstage: false), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'dashboard nav Home',
    );
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
  testWidgets(
    'Fire TV starts at Home and follows sidebar to Live TV to On Now',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = GuideProvider();
      await LastLiveChannel.forProvider(provider).save(
        const ContentItem(
          id: '1',
          name: 'Channel Alpha',
          type: ContentType.live,
        ),
      );
      await WatchHistory.forProvider(provider).save(
        WatchEntry(
          const ContentItem(
            id: 'movie',
            name: 'Continue movie',
            type: ContentType.movies,
          ),
          null,
          const Duration(minutes: 10),
          const Duration(minutes: 90),
          DateTime.now(),
        ),
      );
      final appearance = AppAppearance();
      final session = Session(ProviderRegistry(), const CredentialStore())
        ..provider = provider
        ..account = const Account('demo', 'Active', null)
        ..loading = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: HomeScreen(session: session, appearance: appearance),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard nav Home',
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('dashboard-sidebar'))).width,
        230,
      );
      final sidebar = find.byKey(const ValueKey('dashboard-sidebar'));
      final label = find.byKey(const ValueKey('dashboard-nav-label'));
      expect(label, findsNothing);
      expect(
        find.descendant(of: sidebar, matching: find.byType(Scrollable)),
        findsNothing,
      );
      expect(
        find.descendant(of: sidebar, matching: find.text('Home')),
        findsOneWidget,
      );
      final homeButton = find
          .descendant(of: sidebar, matching: find.byType(TextButton))
          .first;
      expect(tester.getSize(homeButton).height, 44);
      expect(tester.widget<Icon>(find.byIcon(Icons.home_outlined)).size, 23);
      expect(tester.widget<Text>(find.text('Home')).style?.fontSize, 14);
      final continueTitle = find.text('Continue movie');
      expect(tester.getBottomRight(continueTitle).dy, lessThanOrEqualTo(720));
      Focus.of(tester.element(continueTitle)).requestFocus();
      await tester.pumpAndSettle();
      final dashboardScroll = tester
          .widget<SingleChildScrollView>(
            find.byKey(const PageStorageKey('dashboard-scroll')),
          )
          .controller!;
      expect(dashboardScroll.offset, 0);
      expect(
        tester.getSize(find.byKey(const ValueKey('dashboard-sidebar'))).width,
        230,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard Live TV',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('dashboard-sidebar'))).width,
        230,
      );
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard nav Live TV',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard nav TV Guide',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard Live TV',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard On Now',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard Search',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard Live TV',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard nav Home',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard Live TV',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(SeriesCatalogScreen), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('dashboard-sidebar'))).width,
        72,
      );
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(const ValueKey('dashboard-sidebar')),
            matching: find.byIcon(Icons.movie_outlined),
          ),
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('dashboard-sidebar'))).width,
        72,
      );
      expect(find.byType(SeriesCatalogScreen), findsOneWidget);
      final panel = tester.getRect(find.byType(SeriesCatalogScreen));
      expect(tester.widget<Text>(label).data, 'Movies');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(label).data, 'Series');
      final series = find.descendant(
        of: sidebar,
        matching: find.byIcon(Icons.video_library_outlined),
      );
      expect(
        tester.getCenter(label).dy,
        closeTo(tester.getCenter(series).dy, 1),
      );
      expect(
        tester.getTopLeft(label).dx,
        greaterThan(tester.getTopRight(sidebar).dx),
      );
      expect(tester.getRect(find.byType(SeriesCatalogScreen)), panel);
      expect(
        tester
            .widget<SeriesCatalogScreen>(find.byType(SeriesCatalogScreen))
            .type,
        ContentType.movies,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(label, findsNothing);
      expect(
        tester.getSize(find.byKey(const ValueKey('dashboard-sidebar'))).width,
        72,
      );
      expect(find.byType(SeriesCatalogScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'dashboard nav Home',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      appearance.dispose();
    },
  );
  for (final size in [
    (physical: const Size(1280, 720), ratio: 1.5, label: 'scaled TV'),
    (physical: const Size(1280, 720), ratio: 1.0, label: '720p'),
    (physical: const Size(1920, 1080), ratio: 1.0, label: '1080p'),
    (physical: const Size(3840, 2160), ratio: 2.0, label: '4K scaled'),
  ]) {
    testWidgets('compact sidebar fits ${size.label}', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = size.physical;
      tester.view.devicePixelRatio = size.ratio;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final session = Session(ProviderRegistry(), const CredentialStore())
        ..provider = GuideProvider()
        ..account = const Account('demo', 'Active', null)
        ..loading = false;
      final appearance = AppAppearance();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: HomeScreen(session: session, appearance: appearance),
        ),
      );
      await tester.pumpAndSettle();
      final sidebar = find.byKey(const ValueKey('dashboard-sidebar'));
      expect(tester.getSize(sidebar).width, 230);
      expect(tester.takeException(), isNull);
      final navigation = find.descendant(
        of: sidebar,
        matching: find.byKey(const ValueKey('dashboard-navigation-list')),
      );
      expect(navigation, findsOneWidget);
      final scrollable = find.descendant(
        of: navigation,
        matching: find.byType(Scrollable),
      );
      expect(scrollable, findsNothing);
      expect(
        tester.getBottomRight(find.text('Phone companion')).dy,
        lessThanOrEqualTo(tester.getBottomRight(sidebar).dy),
      );
      if (size.label != '720p') {
        expect(find.text('MAIN'), findsOneWidget);
        expect(find.text('DISCOVER'), findsOneWidget);
        expect(find.text('TOOLS'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      appearance.dispose();
    });
  }
  testWidgets('dashboard requires two Back presses before exiting', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    var exits = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final session = Session(ProviderRegistry(), const CredentialStore())
      ..provider = GuideProvider()
      ..account = const Account('demo', 'Active', null)
      ..loading = false;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(session: session, appearance: AppAppearance()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(exits, 0);
    expect(find.text('Press Back again to exit'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(exits, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
