import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/continue_watching_sources.dart';
import 'package:iptv_flutter/data/tmdb_cast_service.dart';
import 'package:iptv_flutter/data/tmdb_artwork_service.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/continue_watching_artwork.dart';
import 'hero_backdrop_test.dart' show fixture;
import 'widget_test.dart' show FakeProvider;

const show = ContentItem(
  id: '42',
  name: 'EN | Example (2025) (English) [4K]',
  type: ContentType.series,
  tmdbId: 77,
);
const movie = ContentItem(
  id: '42',
  name: 'Movie',
  type: ContentType.movies,
  tmdbId: 80,
);
final episode = Episode(
  id: 'e5',
  season: 2,
  number: 5,
  title: 'Watched',
  extension: 'mp4',
  artwork: Uri.parse('https://iptv/episode.jpg'),
);

class Provider extends FakeProvider {
  MediaDetails info(ContentItem item) => MediaDetails(
    item: item,
    synopsis: '',
    tmdbId: item.type == ContentType.movies ? 80 : 77,
    backdrop: Uri.parse('https://iptv/back.jpg'),
    artwork: Uri.parse('https://iptv/poster.jpg'),
  );
  @override
  Future<MediaDetails> getMovieDetails(ContentItem item) async {
    detailCalls++;
    return info(item);
  }

  @override
  Future<SeriesDetails> getSeriesDetails(ContentItem item) async {
    detailCalls++;
    return SeriesDetails(info(item), [episode]);
  }
}

TmdbArtworkService service(List<String> calls) => TmdbArtworkService(
  persist: false,
  client: TmdbCastService(
    persist: false,
    fetch: (uri) async {
      calls.add(uri.path);
      if (uri.path.endsWith('/season/2')) {
        return {
          'episodes': [
            {'episode_number': 3, 'still_path': '/wrong.jpg'},
            {'episode_number': 5, 'still_path': '/watched.jpg'},
          ],
        };
      }
      if (uri.path.endsWith('/images')) {
        return {
          'backdrops': [
            {'file_path': '/other.jpg'},
          ],
        };
      }
      return {'backdrop_path': '/primary.jpg', 'poster_path': '/poster.jpg'};
    },
  ),
);

void main() {
  test(
    'TMDB failures still allow the provider episode and series artwork',
    () async {
      final sources = ContinueWatchingSources(
        item: show,
        episode: episode,
        title: watchingTitle(show),
        pixels: 640,
        provider: Provider(),
        active: () => true,
        service: TmdbArtworkService(
          persist: false,
          client: TmdbCastService(
            persist: false,
            fetch: (_) async => throw StateError('offline'),
          ),
        ),
      );
      expect(await sources.candidates().toList(), [
        'https://iptv/episode.jpg',
        'https://iptv/back.jpg',
        'https://iptv/poster.jpg',
      ]);
    },
  );

  testWidgets('only the visible card requests an image and rebuilds reuse it', (
    tester,
  ) async {
    final calls = <String>[];
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    final metadata = service(calls);
    final images = <String>[];
    Widget cards() => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 212,
          height: 119.25,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final item in [movie, show])
                SizedBox(
                  width: 212,
                  child: ContinueWatchingArtwork(
                    item: item,
                    service: metadata,
                    episode: item == show ? episode : null,
                    readImage: (url) async {
                      images.add(url);
                      return fixture(320, 180);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(cards());
      for (
        var i = 0;
        i < 100 && find.byType(RawImage).evaluate().isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      await tester.pumpWidget(cards());
      await tester.pump();
    });
    expect(images, ['https://image.tmdb.org/t/p/w780/primary.jpg']);
    expect(calls, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'clean labels preserve ambiguous titles and the original provider name',
    () {
      expect(watchingTitle(show), 'Example');
      expect(show.name, 'EN | Example (2025) (English) [4K]');
      for (final title in ['1917', 'Johnny English', 'Blade Runner 2049']) {
        expect(
          watchingTitle(
            ContentItem(id: '1', name: title, type: ContentType.movies),
          ),
          title,
        );
      }
      expect(
        watchingTitle(
          const ContentItem(
            id: '1',
            name: 'Movie (2025) (2025) [HEVC] (Hindi)',
            type: ContentType.movies,
          ),
        ),
        'Movie',
      );
    },
  );
  test(
    'older entries recover the watched episode without writing to history or repeating metadata requests',
    () async {
      final entry = WatchEntry.fromJson(
        WatchEntry(
          show,
          episode,
          const Duration(minutes: 9),
          const Duration(minutes: 35),
          DateTime.utc(2026),
        ).toJson(),
      );
      final before = entry.toJson();
      final provider = Provider();
      final calls = <String>[];
      final sources = ContinueWatchingSources(
        item: entry.item,
        title: watchingTitle(entry.item),
        episode: entry.episode,
        provider: provider,
        service: service(calls),
        pixels: 424,
        active: () => true,
      );
      expect(
        await sources.candidates().first,
        'https://image.tmdb.org/t/p/w300/watched.jpg',
      );
      expect(calls, ['/3/tv/77/season/2']);
      final urls = await sources.candidates().toList();
      expect(urls, [
        'https://image.tmdb.org/t/p/w300/watched.jpg',
        'https://image.tmdb.org/t/p/w780/primary.jpg',
        'https://image.tmdb.org/t/p/w780/other.jpg',
        'https://iptv/episode.jpg',
        'https://iptv/back.jpg',
        'https://iptv/poster.jpg',
        'https://image.tmdb.org/t/p/w342/poster.jpg',
      ]);
      expect(provider.detailCalls, 1);
      expect(calls, hasLength(3));
      expect(entry.toJson(), before);
    },
  );
  test(
    'movie backdrops use physical width and defer IPTV requests until necessary',
    () async {
      final provider = Provider();
      final sources = ContinueWatchingSources(
        item: movie,
        title: 'Movie',
        provider: provider,
        service: service([]),
        pixels: 212,
        active: () => true,
      );
      expect(
        await sources.candidates().first,
        'https://image.tmdb.org/t/p/w300/primary.jpg',
      );
      expect(provider.detailCalls, 0);
      expect(await sources.candidates().toList(), [
        'https://image.tmdb.org/t/p/w300/primary.jpg',
        'https://image.tmdb.org/t/p/w300/other.jpg',
        'https://iptv/back.jpg',
        'https://iptv/poster.jpg',
        'https://image.tmdb.org/t/p/w185/poster.jpg',
      ]);
      expect(sources.thumbnail(Uri.parse('file:///not-an-image')), isNull);
      expect(
        sources.thumbnail(
          Uri.parse('https://image.tmdb.org/t/p/original/image.jpg'),
        ),
        'https://image.tmdb.org/t/p/w300/image.jpg',
      );
    },
  );
  for (final posterOnly in [true, false]) {
    testWidgets(
      'failed and portrait candidates preserve a 16:9 frame (poster only $posterOnly)',
      (tester) async {
        final urls = <String>[];
        final widget = MaterialApp(
          home: Center(
            child: SizedBox(
              width: 212,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ContinueWatchingArtwork(
                  item: movie,
                  provider: Provider(),
                  service: service([]),
                  readImage: (url) async {
                    urls.add(url);
                    if (url.endsWith('other.jpg')) return fixture(200, 300);
                    if (!posterOnly && url.endsWith('/back.jpg')) {
                      return fixture(640, 360);
                    }
                    throw StateError('unavailable');
                  },
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          await tester.pumpWidget(widget);
          for (
            var i = 0;
            i < 100 && find.byType(RawImage).evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
        });
        final layers = tester
            .widgetList<RawImage>(find.byType(RawImage))
            .toList();
        expect(
          tester.getSize(find.byType(ContinueWatchingArtwork)),
          const Size(212, 119.25),
        );
        expect(find.byIcon(Icons.movie_outlined), findsNothing);
        expect(layers, hasLength(posterOnly ? 2 : 1));
        expect(layers.last.fit, posterOnly ? BoxFit.contain : BoxFit.cover);
        if (posterOnly) {
          expect(layers.first.image!.height, lessThanOrEqualTo(64));
          expect(
            layers.last.image!.width / layers.last.image!.height,
            closeTo(2 / 3, .01),
          );
        } else {
          expect(layers.last.alignment, Alignment.center);
          expect(urls, hasLength(3));
          expect(find.byType(ShaderMask), findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
