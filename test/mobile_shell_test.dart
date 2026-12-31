import 'dart:async';
import 'package:iptv_flutter/data/last_live_channel.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:iptv_flutter/presentation/stremora_theme.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_live.dart';
import 'tv_guide_screen_test.dart' show GuideProvider;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/my_list.dart';
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/application/provider_registry.dart';
import 'package:iptv_flutter/data/credential_store.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/presentation/home_screen.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_art.dart';
import 'package:iptv_flutter/presentation/mobile/tablet_media_details.dart';
import 'package:iptv_flutter/presentation/on_now_panel.dart';
import 'movie_catalog_screen_test.dart' show MovieProvider;
import 'series_catalog_screen_test.dart' show CatalogProvider;

Future<void> snapshot(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('MOBILE_SNAPSHOTS')) return;
  final root = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('snapshot')),
  );
  await tester.runAsync(() async {
    final image = await root.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File(
      'build/mobile-$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
  });
}

class LiveOnlyProvider extends GuideProvider {
  @override
  Set<ContentType> get supportedTypes => {ContentType.live};
}

class _DelayedProvider extends GuideProvider {
  final movies = Completer<List<ContentItem>>();
  int movieCalls = 0;
  int seriesCalls = 0;

  @override
  Future<List<ContentItem>> getAllItems(ContentType type) async {
    if (type == ContentType.movies && ++movieCalls == 1) return movies.future;
    if (type == ContentType.series) seriesCalls++;
    return [
      ContentItem(
        id: '42',
        name: 'Latest',
        type: type,
        addedAt: DateTime.utc(2026),
      ),
    ];
  }
}

class _SavedOnlyProvider extends GuideProvider {
  @override
  Future<List<ContentItem>> getAllItems(ContentType type) async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (const bool.fromEnvironment('MOBILE_SNAPSHOTS')) {
      for (final family in ['Roboto', 'MaterialIcons']) {
        final font = FontLoader(family)
          ..addFont(
            rootBundle.load(
              family == 'Roboto'
                  ? 'assets/fonts/Roboto.ttf'
                  : 'fonts/MaterialIcons-Regular.otf',
            ),
          );
        await font.load();
      }
    }
  });
  for (final size in const [Size(390, 844), Size(1180, 820)]) {
    testWidgets(
      'Dashboard survives slow and failed movies and retries only movies at $size',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        final provider = _DelayedProvider();
        await MyList.forProvider(provider).toggle(
          const ContentItem(id: 'm', name: 'Saved', type: ContentType.movies),
        );
        final session = Session(ProviderRegistry(), const CredentialStore())
          ..provider = provider
          ..account = const Account('demo', 'Active', null)
          ..loading = false;
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            builder: (_, child) => TouchScope(child: child!),
            home: HomeScreen(session: session, appearance: AppAppearance()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Recently Added Series'), findsOneWidget);
        expect(find.text('My List'), findsOneWidget);
        provider.movies.completeError(TimeoutException('Feed unavailable'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Unable to load'), findsNothing);
        expect(find.text('My List'), findsOneWidget);
        await tester.tap(find.text('Retry Movies'));
        await tester.pumpAndSettle();
        expect(find.text('Recently Added Movies'), findsOneWidget);
        expect(provider.movieCalls, 2);
        expect(provider.seriesCalls, 1);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'Phone and tablet dashboard My List excludes saved live channels',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final provider = _SavedOnlyProvider();
      final list = MyList.forProvider(provider);
      const movie = ContentItem(
        id: 'm',
        name: 'Film',
        type: ContentType.movies,
      );
      const series = ContentItem(
        id: 's',
        name: 'Show',
        type: ContentType.series,
      );
      const channel = ContentItem(
        id: 'c',
        name: 'News',
        type: ContentType.live,
      );
      await list.saveLiveMembership(channel, {}, general: true);
      await list.toggle(movie);
      await list.toggle(series);
      final session = Session(ProviderRegistry(), const CredentialStore())
        ..provider = provider
        ..account = const Account('demo', 'Active', null)
        ..loading = false;
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => TouchScope(child: child!),
          home: HomeScreen(session: session, appearance: AppAppearance()),
        ),
      );
      for (final size in const [Size(390, 844), Size(1180, 820)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        expect(find.text('My List'), findsOneWidget);
        expect(
          tester
              .widgetList<MobileCard>(find.byType(MobileCard))
              .map((card) => card.item.type),
          [ContentType.movies, ContentType.series],
        );
      }
      await list.toggle(movie);
      await list.toggle(series);
      await tester.pumpAndSettle();
      expect(find.text('My List'), findsNothing);
      expect(list.contains(channel), isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Guide supports agenda, search, rotation and tuning', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 690);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? tuned;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileLive(
            provider: GuideProvider(),
            guide: true,
            tune: (item) async {
              tuned = item.id;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schedule').first);
    await tester.pumpAndSettle();
    expect(find.text('Programme description'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Beta');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Channel Alpha'), findsNothing);
    tester.view.physicalSize = const Size(860, 390);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Channel Beta'));
    await tester.pumpAndSettle();
    expect(tuned, '2');
    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    final tracks = find.byWidgetPredicate(
      (w) =>
          w is SingleChildScrollView &&
          w.controller != null &&
          w.scrollDirection == Axis.horizontal,
    );
    expect(tracks, findsNWidgets(2));
    await tester.drag(tracks.first, const Offset(150, 0));
    await tester.pumpAndSettle();
    final offsets = tester
        .widgetList<SingleChildScrollView>(tracks)
        .map((w) => w.controller!.offset);
    expect(offsets.first, closeTo(offsets.last, 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Phone and tablet Home omit recent channels, On Now and shortcuts',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final provider = LiveOnlyProvider();
      await LastLiveChannel.forProvider(
        provider,
      ).save((await provider.getAllItems(ContentType.live)).first);
      final session = Session(ProviderRegistry(), const CredentialStore())
        ..provider = provider
        ..account = const Account('demo', 'Active', null)
        ..loading = false;
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => TouchScope(child: child!),
          home: HomeScreen(session: session, appearance: AppAppearance()),
        ),
      );
      await tester.pumpAndSettle();
      for (final size in const [
        Size(360, 780),
        Size(780, 360),
        Size(600, 960),
        Size(1280, 800),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        expect(find.text('Recently Watched Live TV Channels'), findsNothing);
        expect(find.byType(OnNowPanel), findsNothing);
        expect(find.byType(MobileCard), findsNothing);
      }
      await tester.binding.setSurfaceSize(const Size(360, 780));
      await tester.pumpAndSettle();
      for (final label in ['Search', 'Recordings', 'TV Guide', 'Recommended']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.byTooltip('Search'), findsOneWidget);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('TV Guide'), findsOneWidget);
      expect(find.text('Recordings'), findsOneWidget);
      expect(find.text('Phone Companion'), findsNothing);
      await tester.binding.setSurfaceSize(const Size(1180, 820));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Phone Companion'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );
  for (final movie in [true, false]) {
    testWidgets(
      'Tablet all titles combines search and categories for movie=$movie',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        final provider = movie ? MovieProvider() : CatalogProvider();
        final session = Session(ProviderRegistry(), const CredentialStore())
          ..provider = provider
          ..account = const Account('demo', 'Active', null)
          ..loading = false;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 1280);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          MaterialApp(
            builder: (_, child) => TouchScope(child: child!),
            home: HomeScreen(session: session, appearance: AppAppearance()),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder finder) async {
          await tester.tap(finder.first);
          await tester.pumpAndSettle();
        }

        final title = movie ? 'Movies' : 'Series';
        await tap(find.byTooltip(title));
        await tap(find.text('All $title'));
        final calls = provider.allCalls;
        final term = movie ? 'MOVIE 1 19' : 'SERIES 1 19';
        await tester.enterText(find.byType(TextField), term);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(
          tester.widget<MobileCard>(find.byType(MobileCard)).item.id,
          '1-19',
        );
        await tap(find.text('Categories'));
        await tap(find.text('Drama'));
        expect(find.text('No titles match your search.'), findsOneWidget);
        await tap(find.text('Drama'));
        await tap(find.text('Crime'));
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pumpAndSettle();
        expect(find.text(term), findsOneWidget);
        expect(
          tester.widget<MobileCard>(find.byType(MobileCard)).item.id,
          '1-19',
        );
        await tap(find.byTooltip('Clear search'));
        expect(
          tester.widget<MobileCard>(find.byType(MobileCard).first).item.id,
          '1-0',
        );
        await tap(find.text('Crime'));
        await tap(find.text('All categories'));
        expect(
          tester.widget<MobileCard>(find.byType(MobileCard).first).item.id,
          '0-0',
        );
        expect(provider.allCalls, calls);
        await tester.pumpWidget(const SizedBox());
        session.dispose();
      },
    );

    testWidgets('touch navigation, rotation and details for movie=$movie', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({});
      final provider = movie ? MovieProvider() : CatalogProvider();
      final session = Session(ProviderRegistry(), const CredentialStore())
        ..provider = provider
        ..account = const Account('demo', 'Active', null)
        ..loading = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: StremoraTheme(
            AppAppearance().preferences,
            reduced: true,
          ).apply(ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto')),
          builder: (context, child) => RepaintBoundary(
            key: const ValueKey('snapshot'),
            child: TouchScope(child: child!),
          ),
          home: HomeScreen(session: session, appearance: AppAppearance()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Recommended'), findsNothing);
      expect(find.byKey(const ValueKey('dashboard-sidebar')), findsNothing);
      await tester.tap(find.text(movie ? 'Movies' : 'Series').last);
      await tester.pumpAndSettle();
      expect(find.byType(MobileHero), findsOneWidget);
      await snapshot(tester, movie ? 'movies' : 'series');
      for (final width in [320, 360, 390, 412, 480, 600, 768, 1024]) {
        for (final size in [
          Size(width.toDouble(), 900),
          Size(900, width.toDouble()),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$size');
        }
      }
      for (final size in const [
        Size(360, 800),
        Size(390, 844),
        Size(844, 390),
        Size(600, 960),
        Size(800, 1280),
        Size(1280, 800),
        Size(1024, 1366),
        Size(1366, 1024),
        Size(480, 790),
        Size(900, 740),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          find.byType(NavigationBar),
          size.shortestSide < 600 ? findsOneWidget : findsNothing,
        );
        expect(find.byType(MobileHero), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$size');
      }
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(TabletMediaHero), findsOneWidget);
      addTearDown(tester.view.display.resetSize);
      for (final size in const [
        Size(1180, 820),
        Size(1366, 1024),
        Size(800, 1280),
        Size(390, 844),
      ]) {
        tester.view.display.size = size;
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          find.byType(size.shortestSide >= 600 ? TabletMediaHero : MobileHero),
          findsOneWidget,
        );
        if (size.width == 1180) {
          await snapshot(
            tester,
            movie ? 'tablet-movie-details' : 'tablet-series-details',
          );
        }
        expect(tester.takeException(), isNull, reason: '$size');
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      await snapshot(tester, 'more');
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('General'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      tester.view.physicalSize = const Size(320, 760);
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 48);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Search').first);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.enterText(find.byType(TextField), 'test title');
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      for (final size in const [
        Size(1280, 800),
        Size(600, 960),
        Size(360, 800),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('test title'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('test title'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });
  }
}
