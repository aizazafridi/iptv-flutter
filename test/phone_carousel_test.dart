import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:iptv_flutter/data/artwork_repository.dart';
import 'package:device_preview/device_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/my_list.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/core/device/windows_preview.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/data/last_live_channel.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_live.dart';
import 'package:iptv_flutter/presentation/player_screen.dart';
import 'guide_player_stability_test.dart' show StableEngine;
import 'tv_guide_screen_test.dart' show GuideProvider;

const sizes = [
  Size(320, 568),
  Size(375, 667),
  Size(360, 640),
  Size(360, 800),
  Size(393, 852),
  Size(412, 915),
  Size(430, 932),
];

PlaybackSource source(ContentItem c) => PlaybackSource(
  uri: Uri.parse('https://example.com/${c.id}'),
  title: c.name,
  isLive: true,
);

class _Provider extends GuideProvider {
  static int serial = 0;
  @override
  final String displayName = 'Carousel ${serial++}';
  final channels = List.generate(
    3000,
    (i) => ContentItem(
      id: '$i',
      name: 'TV $i • International News English (Canada) 4K HD',
      type: ContentType.live,
      categoryId: 'news',
    ),
  );
  int catalogs = 0;
  String? failed;
  Completer<void>? gate;
  @override
  Future<List<ContentItem>> getAllItems(ContentType type) async {
    catalogs++;
    return channels;
  }

  @override
  Future<List<Category>> getCategories(ContentType type) async => [
    Category('news', 'World news', type),
  ];
  @override
  Future<List<ContentItem>> getItems(Category category) async {
    catalogs++;
    return [channels[2], channels[0], channels[1]];
  }

  @override
  Future<PlaybackSource> resolvePlayback(
    ContentItem c, {
    Episode? episode,
  }) async {
    if (c.id == failed) throw StateError('offline');
    if (c.id == '1' && gate != null) await gate!.future;
    return source(c);
  }
}

void main() {
  late _Provider p;
  late StableEngine engine;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    p = _Provider();
    engine = StableEngine();
  });
  Finder card(int i) => find.byKey(ValueKey('phone-channel-$i'));
  final strip = find.byKey(const ValueKey('phone-live-carousel'));
  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.tap(finder.first);
    await t.pumpAndSettle();
  }

  void resize(WidgetTester t, Size size) {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  Widget player({int index = 0, PhoneChannels? list, bool fallback = false}) {
    final item = p.channels[index];
    return PlayerScreen(
      source: source(item),
      item: item,
      liveTvMode: true,
      provider: p,
      engineFactory: () => engine,
      resolveChannel: p.resolvePlayback,
      loadChannels: () => p.getAllItems(ContentType.live),
      phoneChannels: fallback
          ? null
          : list ?? PhoneChannels(rows: p.channels, label: 'World news'),
    );
  }

  Future<void> show(
    WidgetTester t, {
    int index = 0,
    PhoneChannels? list,
    bool fallback = false,
  }) async {
    resize(t, const Size(393, 852));
    await t.pumpWidget(
      MaterialApp(
        home: TouchScope(
          child: player(index: index, list: list, fallback: fallback),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'player carousel paints the logo already cached by the phone list',
    (t) async {
      const url = 'https://example.com/news.png';
      p.channels[0] = ContentItem(
        id: '0',
        name: 'News',
        type: ContentType.live,
        artwork: Uri.parse(url),
      );
      final image = (await t.runAsync(
        () => createTestImage(width: 42, height: 32),
      ))!;
      final provider = ResizeImage.resizeIfNeeded(
        64,
        null,
        const CachedNetworkImageProvider(url, cacheKey: url),
      );
      final key = await provider.obtainKey(ImageConfiguration.empty);
      imageCache.putIfAbsent(
        key,
        () =>
            OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
      );
      addTearDown(() => imageCache.evict(key));
      await show(t);
      expect(ArtworkRepository.wanted(url), isTrue);
      final painted = find.descendant(
        of: card(0),
        matching: find.byType(RawImage),
      );
      expect(t.widget<RawImage>(painted).image?.width, 42);
      t.view.physicalSize = const Size(740, 340);
      await t.pumpAndSettle();
      expect(t.widget<RawImage>(painted).image?.width, 42);
      await t.pumpWidget(const SizedBox());
      expect(ArtworkRepository.wanted(url), isFalse);
    },
  );

  testWidgets(
    'lazy strip follows transport, avoids restarting and suspends timeout while scrolling',
    (t) async {
      await show(t, index: 1500);
      expect(card(1500).hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.equalizer), findsOneWidget);
      expect(
        find.byIcon(Icons.live_tv_rounded).evaluate().length,
        lessThan(14),
      );
      await tap(t, card(1500));
      expect(engine.opens, 1);
      await tap(t, find.byTooltip('Next channel'));
      expect(card(1501).hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: card(1501), matching: find.byIcon(Icons.equalizer)),
        findsOneWidget,
      );
      await tap(t, find.byTooltip('Previous channel'));
      expect(engine.opens, 3);
      final gesture = await t.startGesture(t.getCenter(card(1500)));
      await gesture.moveBy(const Offset(-150, 0));
      await t.pump(const Duration(seconds: 6));
      expect(find.text('View all'), findsOneWidget);
      await gesture.up();
      await t.pumpAndSettle();
      expect(engine.opens, 3);
      expect(engine.surfaces, 1);
      expect(p.catalogs, 0);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.text('View all'), findsNothing);
      expect(find.byTooltip('More'), findsNothing);
      await t.tapAt(const Offset(130, 600));
      await t.pumpAndSettle();
      expect(card(1500).hitTestable(), findsOneWidget);
      await t.tapAt(const Offset(130, 250));
      await t.pumpAndSettle();
      expect(find.text('View all'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Channel title and cached guide change together and dialogs suspend hiding',
    (t) async {
      await show(
        t,
        list: PhoneChannels(
          rows: p.channels.take(2).toList(),
          label: 'World news',
          programmes: {for (final c in p.channels.take(2)) c.id: p.getEpg(c)},
        ),
      );
      expect(find.text('Programme 0'), findsOneWidget);
      await tap(t, card(1));
      expect(find.text('Programme 1'), findsOneWidget);
      expect(find.text('Programme 0'), findsNothing);
      await tap(t, find.byTooltip('Add to My list'));
      await t.pump(const Duration(seconds: 6));
      await tap(t, find.text('Cancel'));
      expect(card(1), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(card(1), findsNothing);
      expect(engine.opens, 2);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'rapid requests discard stale streams, errors keep the original player',
    (t) async {
      await show(t);
      p.gate = Completer();
      await t.tap(card(1));
      await t.pump();
      await t.pump(const Duration(seconds: 6));
      expect(find.text('View all'), findsOneWidget);
      await t.tap(card(2));
      await t.pump();
      p.gate!.complete();
      await t.pumpAndSettle();
      expect(engine.opens, 2);
      expect(
        find.descendant(of: card(2), matching: find.byIcon(Icons.equalizer)),
        findsOneWidget,
      );
      p.failed = '3';
      await tap(t, card(3));
      expect(engine.opens, 2);
      expect(find.textContaining('Could not switch'), findsOneWidget);
      expect(engine.surfaces, 1);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('View all reuses the list and returns to the selected channel', (
    t,
  ) async {
    await show(
      t,
      list: PhoneChannels(
        rows: p.channels.take(3).toList(),
        label: 'All Channels',
      ),
    );
    await tap(t, find.text('View all'));
    expect(find.byType(MobileLive), findsOneWidget);
    await tap(t, find.text(p.channels[1].name));
    expect(
      find.descendant(of: card(1), matching: find.byIcon(Icons.equalizer)),
      findsOneWidget,
    );
    expect(p.catalogs, 0);
    expect(engine.surfaces, 1);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'category, search, saved group and recent reuse the browser ordering',
    (t) async {
      resize(t, const Size(430, 932));
      p.channels.removeRange(4, p.channels.length);
      final list = MyList.forProvider(p);
      await list.load();
      final group = await list.groups.create('News');
      await list.saveLiveMembership(p.channels[1], {group}, general: false);
      await list.saveLiveMembership(p.channels[0], {}, general: true);
      final last = LastLiveChannel.forProvider(p);
      await last.save(p.channels[0]);
      await last.save(p.channels[1]);
      PhoneChannels? captured;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MobileLive(
              provider: p,
              tune: (_) async {},
              onPhoneTune: (_, sequence) async {
                captured = sequence;
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, find.text(p.channels[0].name));
      expect(captured!.rows.map((c) => c.id), ['0', '1', '2', '3']);
      await tap(t, find.text('Recent'));
      await tap(t, find.text(p.channels[1].name));
      expect(captured!.rows.map((c) => c.id), ['1', '0']);
      await tap(t, find.text('My List'));
      await tap(t, find.text(p.channels[1].name));
      expect(captured!.rows.length, 2);
      await t.ensureVisible(find.text('News'));
      await tap(t, find.text('News'));
      await tap(t, find.text(p.channels[1].name));
      expect(captured!.groupId, group);
      expect(captured!.rows.single.id, '1');
      await t.ensureVisible(find.textContaining('Categories'));
      await tap(t, find.textContaining('Categories'));
      await tap(t, find.text('World news'));
      await tap(t, find.text(p.channels[2].name));
      expect(captured!.rows.map((c) => c.id), ['2', '0', '1']);
      await t.enterText(find.byType(TextField), 'tv 1');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      await tap(t, find.text(p.channels[1].name));
      expect(captured!.rows.single.id, '1');
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'membership edits update the group without interrupting playback',
    (t) async {
      final list = MyList.forProvider(p);
      await list.load();
      final id = await list.groups.create('Morning');
      for (final c in p.channels.take(2)) {
        await list.saveLiveMembership(c, {id}, general: false);
      }
      await show(
        t,
        list: PhoneChannels(
          rows: p.channels.take(2).toList(),
          label: 'Morning',
          filter: 'group:$id',
        ),
      );
      await list.saveLiveMembership(p.channels[0], {}, general: false);
      await t.pumpAndSettle();
      expect(card(0), findsNothing);
      expect(card(1), findsOneWidget);
      await list.saveLiveMembership(p.channels[1], {}, general: false);
      await t.pumpAndSettle();
      expect(find.text('Morning'), findsNothing);
      expect(engine.opens, 1);
      expect(p.catalogs, 0);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'no alternatives and missing context stay hidden until user navigation',
    (t) async {
      await show(t, fallback: true);
      expect(p.catalogs, 0);
      expect(find.text('View all'), findsNothing);
      await tap(t, find.byTooltip('Next channel'));
      expect(p.catalogs, 1);
      expect(card(1), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('single channel and tablet have no carousel', (t) async {
    await show(
      t,
      list: PhoneChannels(rows: [p.channels.first], label: 'Only'),
    );
    expect(find.text('Only'), findsNothing);
    t.view.physicalSize = const Size(800, 1280);
    await t.pumpAndSettle();
    expect(strip, findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'compact phones keep the transport and bottom row clear at large text sizes',
    (t) async {
      await show(t);
      t.platformDispatcher.textScaleFactorTestValue = 1.65;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.view.padding = const FakeViewPadding(
        top: 24,
        bottom: 24,
        left: 10,
        right: 10,
      );
      addTearDown(t.view.resetPadding);
      for (final size in sizes) {
        for (final s in [size, size.flipped]) {
          t.view.physicalSize = s;
          await t.pumpAndSettle();
          if (find.byTooltip('Pause').evaluate().isEmpty) {
            await t.tapAt(t.getCenter(find.byType(PlayerScreen)));
            await t.pumpAndSettle();
          }
          expect(card(0), findsOneWidget, reason: '$s');
          expect(
            t.getRect(card(0)).top,
            greaterThanOrEqualTo(t.getRect(find.byTooltip('Pause')).bottom),
          );
          expect(
            t.getRect(card(0)).bottom,
            lessThanOrEqualTo(t.getRect(find.byTooltip('Fullscreen')).top),
          );
          expect(t.takeException(), isNull);
        }
      }
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Device Preview phone matrix in portrait and landscape',
    (t) async {
      resize(t, const Size(1560, 1120));
      await t.pumpWidget(
        WindowsPreview.wrap(
          MaterialApp(
            // ignore: deprecated_member_use
            useInheritedMediaQuery: true,
            builder: (context, child) => WindowsPreview.active(context)
                ? WindowsPreview.compose(context, TouchScope(child: child!))
                : const SizedBox(),
            home: player(),
          ),
        ),
      );
      await t.pumpAndSettle();
      BuildContext context() => t.element(find.byType(PlayerScreen));
      for (final size in sizes) {
        final preset = WindowsPreview.devices.firstWhere(
          (d) => d.screenSize == size,
        );
        DevicePreview.selectDevice(context(), preset.identifier);
        await t.pumpAndSettle();
        for (final target in [size, size.flipped]) {
          if (MediaQuery.sizeOf(context()) != target) {
            await tap(t, find.text('Orientation'));
          }
          expect(MediaQuery.sizeOf(context()), target);
          if (find.byTooltip('Pause').evaluate().isEmpty) {
            await t.tapAt(
              t.getCenter(find.byType(PlayerScreen)) + const Offset(12, 0),
            );
            await t.pumpAndSettle();
          }
          expect(card(0), findsOneWidget, reason: '$target');
          expect(t.takeException(), isNull);
        }
      }
      expect(engine.surfaces, 1);
      await t.pumpWidget(const SizedBox());
    },
    skip: !const bool.fromEnvironment('DEVICE_PREVIEW'),
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
