import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:device_preview/device_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/my_list.dart';
import 'package:iptv_flutter/application/theme_preferences.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/core/device/windows_preview.dart';
import 'package:iptv_flutter/data/tmdb_artwork_service.dart';
import 'package:iptv_flutter/data/tmdb_cast_service.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/cinematic_movie_details.dart';
import 'package:iptv_flutter/presentation/cinematic_series_details.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_details.dart';
import 'package:iptv_flutter/presentation/mobile/tablet_media_details.dart';
import 'package:iptv_flutter/presentation/stremora_theme.dart';
import 'widget_test.dart' show FakeProvider;

const series = ContentItem(
  id: 'tablet-s',
  name: 'Tell Me Lies',
  type: ContentType.series,
);
const movie = ContentItem(
  id: 'tablet-m',
  name: 'Ocean',
  type: ContentType.movies,
  categoryId: 'films',
);
const show = MediaDetails(
  item: series,
  synopsis: 'Synopsis',
  genre: 'Drama',
  cast: 'A Person',
);
const film = MediaDetails(
  item: movie,
  synopsis: 'Film synopsis',
  genre: 'Adventure',
  duration: '02:15:00',
  rating: '8.2',
  releaseDate: '2024',
  cast: 'One Actor',
);
Episode episode(int i, {int season = 1, String? title}) => Episode(
  id: '$season-$i',
  number: i,
  season: season,
  extension: 'mp4',
  duration: '00:50:12',
  title:
      title ??
      'Tell Me Lies - S0${season}E${i.toString().padLeft(2, "0")} - Title $i',
  synopsis: 'A long episode description. ' * 14,
);
final rows = [for (var i = 1; i <= 500; i++) episode(i), episode(1, season: 2)];

class _Art extends TmdbArtworkService {
  _Art() : super(client: TmdbCastService(), persist: false);
  int calls = 0;
  Completer<HeroArtwork>? slow;
  @override
  Future<HeroArtwork> heroArtwork(MediaDetails info) async {
    calls++;
    if (slow != null) return slow!.future;
    return const HeroArtwork();
  }
}

void size(WidgetTester t, Size s) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = s;
  t.view.display.size = s;
  addTearDown(t.view.display.resetSize);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Future<void> cache(
  WidgetTester t,
  String url, {
  bool poster = false,
  bool portrait = false,
}) async {
  final image = (await t.runAsync(
    () => createTestImage(
      width: portrait ? 200 : 640,
      height: portrait ? 300 : 360,
    ),
  ))!;
  final provider = ResizeImage(
    CachedNetworkImageProvider(url, cacheKey: url),
    width: poster ? 500 : 1280,
    height: poster ? 750 : 800,
    policy: ResizeImagePolicy.fit,
  );
  final key = await provider.obtainKey(ImageConfiguration.empty);
  imageCache.putIfAbsent(
    key,
    () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
  );
  addTearDown(() => imageCache.evict(key));
}

void main() {
  late FakeProvider p;
  late _Art art;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    p = FakeProvider();
    art = _Art();
  });
  Widget seriesPage({
    MediaDetails info = show,
    List<Episode>? items,
    Future<void> Function(Episode, bool)? play,
  }) => CinematicSeriesDetails(
    provider: p,
    info: info,
    episodes: items ?? rows,
    artworkService: art,
    resolving: false,
    onPlay: play ?? (_, _) async {},
  );
  Widget moviePage({
    MediaDetails info = film,
    WatchEntry? entry,
    ValueChanged<bool>? play,
  }) => CinematicMovieDetails(
    provider: p,
    info: info,
    previous: entry,
    artworkService: art,
    resolving: false,
    onPlay: play ?? (_) {},
  );
  Widget app(
    Widget child, {
    AppPalette palette = AppPalette.classic,
    double scale = 1,
    double? pane,
  }) => MaterialApp(
    theme: StremoraTheme(ThemePreferences(palette: palette)).apply(ThemeData()),
    home: Scaffold(
      body: Builder(
        builder: (context) => TouchScope(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              size: pane == null
                  ? null
                  : Size(pane, MediaQuery.sizeOf(context).height),
            ),
            child: SizedBox(width: pane, child: child),
          ),
        ),
      ),
    ),
  );
  Future<void> tap(WidgetTester t, Finder target) async {
    if (target.hitTestable().evaluate().isEmpty) await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  test('episode formatting preserves meaningful numbers and punctuation', () {
    String title(String value) =>
        tabletEpisodeTitle(series.name, episode(1, title: value));
    expect(
      title('1. Tell Me Lies - S01E01 - Lightning Strikes'),
      '1. Lightning Strikes',
    );
    expect(title('Tell Me Lies – 1x1 – 1984 - Part 2'), '1. 1984 - Part 2');
    expect(title('S1 E1: 24 Hours'), '1. 24 Hours');
    expect(
      title('Tell Me Lies - S02E01 - Part 2'),
      '1. Tell Me Lies - S02E01 - Part 2',
    );
    expect(title('Other - S01E01 - Test'), '1. Other - S01E01 - Test');
    expect(title(''), 'Episode 1');
    expect(tabletRuntime('00:50:12'), '50 min');
    expect(tabletRuntime('01:05:20'), '1h 5m');
    for (final bad in ['', '60:89', '00:00:00', 'unknown', '-1:15:00']) {
      expect(tabletRuntime(bad), isEmpty);
    }
    expect(
      [
        430,
        600,
        744,
        820,
        960,
        1180,
        1366,
      ].map((w) => tabletEpisodeColumns(w.toDouble(), TextScaler.noScaling)),
      [1, 2, 2, 2, 3, 3, 4],
    );
    expect(tabletEpisodeColumns(1180, TextScaler.linear(2)), 2);
  });
  testWidgets('movie actions, related posters, cast and compact fallback', (
    t,
  ) async {
    size(t, const Size(1180, 820));
    bool? restart;
    final saved = WatchEntry(
      movie,
      null,
      const Duration(minutes: 2),
      const Duration(hours: 2),
      DateTime.now(),
    );
    await t.pumpWidget(
      app(moviePage(entry: saved, play: (value) => restart = value)),
    );
    await t.pumpAndSettle();
    expect(find.text('Ocean'), findsOneWidget);
    expect(find.text('Episodes'), findsNothing);
    expect(find.byKey(const ValueKey('tablet-text')), findsOneWidget);
    expect(find.textContaining('2h 15m'), findsOneWidget);
    expect(find.textContaining('Provider 8.2'), findsOneWidget);
    await tap(t, find.text('Resume'));
    expect(restart, false);
    await tap(t, find.byTooltip('Start over'));
    expect(restart, true);
    await tap(t, find.text('My List'));
    expect(MyList.forProvider(p).contains(movie), true);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tap(t, find.text('More like this'));
    expect(find.text('Example title'), findsOneWidget);
    await tap(t, find.text('Cast & Crew'));
    expect(find.text('One Actor'), findsOneWidget);
    t.view.physicalSize = const Size(820, 1180);
    await t.pumpAndSettle();
    expect(find.text('One Actor'), findsOneWidget);
    expect(art.calls, 1);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'restored season, watched and partial progress, playback and rotation',
    (t) async {
      size(t, const Size(1180, 820));
      final history = WatchHistory.forProvider(p);
      const full = Duration(minutes: 40);
      await history.save(
        WatchEntry(series, rows.first, full, full, DateTime.utc(2025)),
      );
      await history.save(
        WatchEntry(
          series,
          rows[1],
          const Duration(minutes: 10),
          full,
          DateTime.utc(2026),
        ),
      );
      (String, bool)? selected;
      await t.pumpWidget(
        app(
          seriesPage(
            play: (e, r) async {
              selected = (e.id, r);
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Resume S1 E2'), findsOneWidget);
      expect(find.byType(TabletEpisodeCard).evaluate().length, lessThan(30));
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .25,
      );
      expect(find.text('1. Title 1'), findsOneWidget);
      expect(find.text('30 min left'), findsOneWidget);
      await tap(t, find.text('Resume S1 E2'));
      expect(selected, ('1-2', false));
      await tap(t, find.text('1. Title 1'));
      expect(selected, ('1-1', true));
      await tap(t, find.byType(DropdownButton<int>));
      await tap(t, find.text('Season 2').last);
      expect(find.byKey(const ValueKey('2-1')), findsOneWidget);
      await tap(t, find.text('Details'));
      t.view.physicalSize = const Size(820, 1180);
      await t.pumpAndSettle();
      expect(find.byType(TabletEpisodeCard), findsNothing);
      await tap(t, find.text('Episodes'));
      expect(find.byKey(const ValueKey('2-1')), findsOneWidget);
      await history.save(
        WatchEntry(series, rows.last, full, full, DateTime.now()),
      );
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'long seasons keep the same episode in view across rotation and tab switches',
    (t) async {
      size(t, const Size(1180, 820));
      await t.pumpWidget(app(seriesPage()));
      await t.pumpAndSettle();
      final list = t.widget<CustomScrollView>(
        find.byType(CustomScrollView).first,
      );
      list.controller!.jumpTo(6800);
      await t.pumpAndSettle();
      final anchor = t
          .widget<TabletEpisodeCard>(
            find.byType(TabletEpisodeCard).hitTestable().first,
          )
          .episode;
      expect(anchor.number, greaterThan(30));
      expect(find.byType(BackButton).hitTestable(), findsOneWidget);
      await tap(t, find.text('Cast & Crew'));
      await tap(t, find.text('Episodes'));
      expect(find.byKey(ValueKey(anchor.id)).hitTestable(), findsOneWidget);
      t.view.physicalSize = const Size(820, 1180);
      await t.pumpAndSettle();
      expect(find.byKey(ValueKey(anchor.id)).hitTestable(), findsOneWidget);
      expect(art.calls, 1);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'non-touch hosts keep cinematic details and never use the tablet route',
    (t) async {
      size(t, const Size(1280, 800));
      for (final page in [
        moviePage(),
        seriesPage(items: rows.take(2).toList()),
      ]) {
        await t.pumpWidget(MaterialApp(home: Scaffold(body: page)));
        await t.pumpAndSettle();
        expect(find.byType(TabletMediaDetailsPage), findsNothing);
        expect(find.byType(MobileDetails), findsNothing);
      }
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('portrait provider backdrop falls through to a fitted poster', (
    t,
  ) async {
    size(t, const Size(1180, 820));
    const url = 'https://example.org/poster.jpg';
    await cache(t, url, portrait: true);
    await cache(t, url, portrait: true, poster: true);
    await t.pumpWidget(
      app(
        moviePage(
          info: MediaDetails(
            item: movie,
            synopsis: 'Short',
            artwork: Uri.parse(url),
            backdrop: Uri.parse(url),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('tablet-poster')), findsOneWidget);
    expect(t.widget<RawImage>(find.byType(RawImage)).fit, BoxFit.contain);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('slow and failed TMDB lookup never blocks the player', (t) async {
    size(t, const Size(1180, 820));
    art.slow = Completer();
    var calls = 0;
    await t.pumpWidget(app(moviePage(play: (_) => calls++)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('tablet-art-loading')), findsOneWidget);
    await tap(t, find.text('Play'));
    expect(calls, 1);
    art.slow!.completeError(Exception('Offline'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('tablet-text')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'split screen and large text across all palettes, single season specials',
    (t) async {
      size(t, const Size(820, 1180));
      final info = MediaDetails(
        item: ContentItem(
          id: 'special',
          name: 'A wonderfully long title ' * 5,
          type: ContentType.series,
        ),
        synopsis: 'Long synopsis ' * 60,
        genre: 'Drama, Mystery',
      );
      for (final palette in AppPalette.values) {
        await t.pumpWidget(
          app(
            seriesPage(info: info, items: [episode(1, season: 0)]),
            scale: 1.8,
            pane: 375,
            palette: palette,
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(TabletMediaHero), findsOneWidget);
        expect(find.byType(DropdownButton<int>), findsNothing);
        await t.scrollUntilVisible(
          find.text('Specials'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Specials'), findsOneWidget);
        expect(find.text('Read more'), findsOneWidget);
        await t.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, 1800),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('phone portrait and landscape keep the phone layout', (t) async {
    size(t, const Size(393, 852));
    for (final s in const [Size(393, 852), Size(852, 393)]) {
      t.view.physicalSize = s;
      await t.pumpWidget(app(moviePage()));
      await t.pumpAndSettle();
      expect(find.byType(MobileDetails), findsOneWidget);
      expect(find.byType(TabletMediaHero), findsNothing);
    }
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Device Preview tablet matrix for both titles and orientations',
    (t) async {
      size(t, const Size(1560, 1120));
      const url = 'https://example.org/wide.jpg';
      await cache(t, url);
      final toggle = ValueNotifier(true);
      addTearDown(toggle.dispose);
      await t.pumpWidget(
        WindowsPreview.wrap(
          MaterialApp(
            // ignore: deprecated_member_use
            useInheritedMediaQuery: true,
            builder: (context, child) => WindowsPreview.active(context)
                ? WindowsPreview.compose(context, TouchScope(child: child!))
                : child!,
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: toggle,
                builder: (_, isSeries, _) => isSeries
                    ? seriesPage(
                        info: MediaDetails(
                          item: series,
                          synopsis: 'Series synopsis',
                          genre: 'Drama',
                          backdrop: Uri.parse(url),
                        ),
                      )
                    : moviePage(
                        info: MediaDetails(
                          item: movie,
                          synopsis: 'Movie synopsis',
                          backdrop: Uri.parse(url),
                        ),
                      ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final hero = find.byType(TabletMediaHero);
      BuildContext context() => t.element(hero);
      for (final isSeries in [true, false]) {
        toggle.value = isSeries;
        await t.pumpAndSettle();
        for (final s in const [
          Size(820, 1180),
          Size(600, 960),
          Size(744, 1133),
          Size(800, 1280),
          Size(834, 1210),
          Size(1024, 1366),
          Size(1032, 1376),
        ]) {
          final model = WindowsPreview.devices.firstWhere(
            (d) =>
                d.screenSize == s &&
                d.identifier.type == DeviceType.tablet &&
                (s.width != 820 || d.name == 'iPad Air (5th gen)'),
          );
          DevicePreview.selectDevice(context(), model.identifier);
          await t.pumpAndSettle();
          for (final window in [s, s.flipped]) {
            if (MediaQuery.sizeOf(context()) != window) {
              await t.tap(find.text('Orientation'));
              await t.pumpAndSettle();
            }
            expect(MediaQuery.sizeOf(context()), window);
            expect(
              find.text(isSeries ? series.name : movie.name),
              findsOneWidget,
            );
            final wide = window.width > window.height;
            expect(
              find.byKey(ValueKey(wide ? 'tablet-wide' : 'tablet-portrait')),
              findsOneWidget,
            );
            if (window.width == 1180) {
              expect(t.getSize(hero).height, inInclusiveRange(320, 400));
            }
            if (isSeries) {
              final grid = t.widget<SliverGrid>(
                find
                    .descendant(
                      of: find.byType(TabletMediaDetailsPage),
                      matching: find.byType(SliverGrid),
                    )
                    .first,
              );
              expect(
                (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
                    .crossAxisCount,
                wide
                    ? (window.width - model.rotatedSafeAreas!.horizontal >= 1200
                          ? 4
                          : 3)
                    : window.width < 900
                    ? 2
                    : 3,
              );
            }
            expect(t.takeException(), isNull);
          }
        }
      }
      expect(art.calls, 2);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    skip: !WindowsPreview.requested,
  );
}
