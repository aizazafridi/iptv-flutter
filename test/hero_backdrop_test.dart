import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:iptv_flutter/application/theme_preferences.dart';
import 'package:iptv_flutter/presentation/stremora_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/data/tmdb_artwork_service.dart';
import 'package:iptv_flutter/data/tmdb_cast_service.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/hero_backdrop.dart';

const movie = ContentItem(id: 'm', type: ContentType.movies, name: 'Fixture');
const series = ContentItem(id: 's', type: ContentType.series, name: 'Fixture');
MediaDetails details(ContentItem item) => MediaDetails(
  item: item,
  synopsis: '',
  tmdbId: 9,
  backdrop: Uri.parse('https://provider/${item.id}.jpg'),
  artwork: Uri.parse('https://provider/poster.jpg'),
);

Future<ui.ImmutableBuffer> fixture(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xffbcbcbc), BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return ui.ImmutableBuffer.fromUint8List(bytes!.buffer.asUint8List());
}

void main() {
  test(
    'cover measures the right artwork area and keeps ordinary widescreen art full height',
    () {
      const tv = HeroSizing(Size(1800, 350), 1);
      const normal = Size(1920, 1080);
      expect(tv.artwork(normal).width, closeTo(1244.44, .01));
      expect(tv.crop(normal), closeTo(.50, .001));
      for (final hero in [
        tv,
        const HeroSizing(Size(2200, 350), 1),
        const HeroSizing(Size(800, 350), 1),
      ]) {
        for (final image in [
          normal,
          const Size(2400, 1000),
          const Size(320, 180),
        ]) {
          final region = hero.artwork(image);
          expect(region.width / hero.area.width, inInclusiveRange(.65, .70));
          expect(region.height, hero.area.height);
          expect(hero.fit(image), BoxFit.cover);
        }
      }
      expect(tv.fit(const Size(1050, 1000)), BoxFit.contain);
      expect(tv.fit(const Size(12000, 1000)), BoxFit.contain);
    },
  );
  test('uses physical hero bounds, device memory and a bounded decode', () {
    expect(const HeroSizing(Size(640, 160), 2).variant, 'w780');
    expect(const HeroSizing(Size(900, 180), 2).variant, 'w1280');
    const large = HeroSizing(Size(1800, 350), 2);
    expect(large.variant, 'original');
    expect(
      const HeroSizing(Size(1800, 350), 2, limited: true).variant,
      'w1280',
    );
    expect(large.decodeWidth(const Size(7680, 4320)), 2489);
    expect(large.decodeWidth(const Size(320, 180)), 320);
    expect(large.decodeWidth(const Size(9000, 1750)), 2560);
  });
  test(
    'prefers plain landscapes, rejects portrait, square and invalid paths',
    () {
      final art = HeroArtwork.fromTmdb(
        {'backdrop_path': '/text.jpg'},
        {
          'backdrops': [
            {'file_path': '/text.jpg', 'iso_639_1': 'en'},
            {'file_path': '/bad.jpg', 'width': 500, 'height': 800},
            {'file_path': '/square.jpg', 'width': 500, 'height': 500},
            {'file_path': '/small.jpg', 'width': 60, 'height': 30},
            {'file_path': '//foreign/other.jpg'},
            {'file_path': '/clean.jpg', 'width': 1280, 'height': 720},
          ],
        },
      );
      expect(art.paths, ['/clean.jpg', '/text.jpg']);
      final urls = const HeroSizing(
        Size(1000, 350),
        1,
      ).sources(details(movie), art).map((s) => s.url);
      expect(urls, [
        'https://image.tmdb.org/t/p/w780/clean.jpg',
        'https://image.tmdb.org/t/p/w780/text.jpg',
        'https://provider/m.jpg',
        'https://provider/poster.jpg',
      ]);
    },
  );
  for (final item in [movie, series]) {
    test(
      '${item.type} shares images with the logo and reuses metadata',
      () async {
        final calls = <String>[];
        final service = TmdbArtworkService(
          persist: false,
          client: TmdbCastService(
            persist: false,
            fetch: (uri) async {
              calls.add(uri.path);
              if (uri.path.endsWith('/images')) {
                return {
                  'logos': [
                    {'file_path': '/logo.png', 'iso_639_1': 'en'},
                  ],
                  'backdrops': [
                    {'file_path': '/alternate.jpg'},
                    {'file_path': '/first.jpg'},
                  ],
                };
              }
              return {'backdrop_path': '/first.jpg'};
            },
          ),
        );
        final info = details(item);
        final hero = service.heroArtwork(info);
        expect((await service.titleLogo(info))?.path, '/t/p/w500/logo.png');
        expect((await hero).paths, ['/first.jpg', '/alternate.jpg']);
        await service.heroArtwork(info);
        final kind = item == movie ? 'movie' : 'tv';
        expect(calls, unorderedEquals(['/3/$kind/9', '/3/$kind/9/images']));
      },
    );
  }

  test(
    'invalid URLs drop out and duplicate provider artwork can fall back to a poster',
    () {
      const sizing = HeroSizing(Size(1100, 180), 1);
      final url = Uri.parse('https://provider/art.jpg');
      expect(
        sizing
            .sources(
              MediaDetails(
                item: movie,
                synopsis: '',
                backdrop: url,
                artwork: url,
              ),
              const HeroArtwork(),
            )
            .map((e) => e.poster),
        [false, true],
      );
      expect(
        sizing.sources(
          MediaDetails(
            item: movie,
            synopsis: '',
            backdrop: Uri.parse('file:///foo'),
            artwork: Uri.parse('missing'),
          ),
          const HeroArtwork(),
        ),
        isEmpty,
      );
    },
  );

  for (final palette in [AppPalette.classic, AppPalette.arctic]) {
    testWidgets(
      'painted hero blends from ${palette.name} across the actual artwork edge',
      (tester) async {
        final key = GlobalKey();
        final skin = StremoraTheme(ThemePreferences(palette: palette));
        final service = TmdbArtworkService(
          persist: false,
          client: TmdbCastService(persist: false, fetch: (_) async => {}),
        );
        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(extensions: [skin]),
              home: Center(
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 720,
                    height: 150,
                    child: ColoredBox(
                      color: skin.background,
                      child: HeroBackdrop(
                        info: details(movie),
                        service: service,
                        readImage: (_) => fixture(640, 360),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          for (
            var i = 0;
            i < 100 && find.byType(RawImage).evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
        });
        final hero = tester.getRect(find.byType(HeroBackdrop));
        final image = tester.getRect(find.byType(RawImage));
        expect(image.right, hero.right);
        expect(image.height, hero.height);
        expect(image.width, closeTo(504, .01));
        expect(
          tester.widget<RawImage>(find.byType(RawImage)).fit,
          BoxFit.cover,
        );
        expect(
          find.descendant(
            of: find.byType(HeroBackdrop),
            matching: find.byType(ShaderMask),
          ),
          findsNothing,
        );
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        final bytes = await tester.runAsync(() async {
          final snapshot = await boundary.toImage();
          try {
            return await snapshot.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
          } finally {
            snapshot.dispose();
          }
        });
        int red(int x, [int y = 75]) => bytes!.getUint8((y * 720 + x) * 4);
        expect(red(216), closeTo(red(215), 2));
        expect(
          red(360),
          inExclusiveRange(
            palette == AppPalette.classic ? red(215) : 188,
            palette == AppPalette.classic ? 188 : red(215),
          ),
        );
        expect(red(690), closeTo(188, 1));
        expect((red(690, 149) - 188).abs(), greaterThan(5));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'failed primary and portrait alternative advance to the provider without resizing the hero',
    (tester) async {
      final urls = <String>[];
      final service = TmdbArtworkService(
        persist: false,
        client: TmdbCastService(
          persist: false,
          fetch: (uri) async => uri.path.endsWith('/images')
              ? {
                  'backdrops': [
                    {'file_path': '/alt.jpg'},
                  ],
                }
              : {'backdrop_path': '/broken.jpg'},
        ),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 720,
                height: 360,
                child: HeroBackdrop(
                  info: details(movie),
                  service: service,
                  readImage: (url) async {
                    urls.add(url);
                    if (url.endsWith('broken.jpg')) throw StateError('offline');
                    if (url.endsWith('alt.jpg')) return fixture(200, 400);
                    return fixture(320, 180);
                  },
                ),
              ),
            ),
          ),
        );
        for (
          var i = 0;
          i < 100 && find.byType(RawImage).evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      expect(urls.map((e) => Uri.parse(e).pathSegments.last), [
        'broken.jpg',
        'alt.jpg',
        'm.jpg',
      ]);
      final layer = tester.widget<RawImage>(find.byType(RawImage));
      expect(layer.fit, BoxFit.cover);
      expect(layer.image!.width, 320);
      expect(tester.getSize(find.byType(HeroBackdrop)), const Size(720, 360));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'late work cannot replace a new title, and invalid landscapes fall back to a fitted poster',
    (tester) async {
      final slow = Completer<ui.ImmutableBuffer>();
      final requests = <String>[];
      final service = TmdbArtworkService(
        persist: false,
        client: TmdbCastService(persist: false, fetch: (uri) async => {}),
      );
      Widget build(ContentItem item) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: 720,
            height: 150,
            child: HeroBackdrop(
              info: details(item),
              service: service,
              readImage: (url) {
                requests.add(url);
                if (url.endsWith('m.jpg')) return slow.future;
                if (url.endsWith('s.jpg')) return fixture(360, 360);
                return fixture(240, 360);
              },
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(build(movie));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pumpWidget(build(series));
        for (
          var i = 0;
          i < 100 && find.byType(RawImage).evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
        slow.complete(await fixture(640, 360));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      });
      expect(requests, [
        'https://provider/m.jpg',
        'https://provider/s.jpg',
        'https://provider/poster.jpg',
      ]);
      final layers = tester
          .widgetList<RawImage>(find.byType(RawImage))
          .toList();
      expect(layers, hasLength(2));
      expect(layers.first.image!.height, lessThanOrEqualTo(64));
      expect(layers.last.fit, BoxFit.contain);
      expect(
        layers.last.image!.width / layers.last.image!.height,
        closeTo(2 / 3, .01),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
