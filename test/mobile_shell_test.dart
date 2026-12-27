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
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/application/provider_registry.dart';
import 'package:iptv_flutter/data/credential_store.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/presentation/home_screen.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_art.dart';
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
    'Home uses compact channel cards and keeps shortcuts off the feed',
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
      expect(find.text('Recently Watched Live TV Channels'), findsOneWidget);
      final card = find.byType(MobileCard);
      expect(tester.getSize(card).width, lessThan(100));
      expect(tester.getSize(card).height, lessThan(150));
      for (final label in ['Search', 'Recordings', 'TV Guide', 'Recommended']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.byTooltip('Search'), findsOneWidget);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('TV Guide'), findsOneWidget);
      expect(find.text('Recordings'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );
  for (final movie in [true, false]) {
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
      expect(find.byType(MobileHero), findsOneWidget);
      for (final size in const [
        Size(1366, 1024),
        Size(800, 1280),
        Size(390, 844),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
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
