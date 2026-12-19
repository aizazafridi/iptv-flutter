import 'dart:convert';
import 'dart:async';
import 'package:iptv_flutter/data/xtream/configured_xtream_provider.dart';
import 'dart:isolate';
import 'package:iptv_flutter/application/recent_items.dart';
import 'dart:io' as io;
import 'package:test/test.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/data/xtream/xtream_client.dart';
import 'package:iptv_flutter/data/xtream/xtream_provider.dart';

class FixtureClient extends XtreamClient {
  dynamic fixture;
  String? lastAction;
  Map<String, String> lastParams = {};
  FixtureClient()
    : super(
        const ProviderConfig(
          providerId: 'xtream',
          server: 'https://example.com/prefix',
          username: 'user name',
          password: 'p/a',
        ),
      );
  @override
  Future<dynamic> request({
    dynamic Function(dynamic)? transform,
    String? action,
    Map<String, String> params = const {},
  }) async {
    lastAction = action;
    lastParams = params;
    return transform == null ? fixture : transform(fixture);
  }
}

void main() {
  test(
    'profile feed stops on timeout and can retry with a fresh worker',
    () async {
      final server = await io.HttpServer.bind(
        io.InternetAddress.loopbackIPv4,
        0,
      );
      final first = Completer<void>();
      server.listen((request) async {
        if (!first.isCompleted) {
          first.complete();
          await request.response.done.catchError((Object _) {});
          return;
        }
        request.response.write(
          jsonEncode([
            {
              'stream_id': 7,
              'name': 'Film',
              'direct_source': 'https://example.org/video',
              'added': '1700000000',
            },
          ]),
        );
        await request.response.close();
      });
      final provider = ConfiguredXtreamProvider(
        ProviderConfig(
          providerId: 'xtream',
          server: 'http://127.0.0.1:${server.port}',
          username: 'demo',
          password: 'test',
        ),
      );
      try {
        await expectLater(
          provider.startupCatalog(
            ContentType.movies,
            const Duration(seconds: 1),
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(first.isCompleted, isTrue);
        final rows = await provider.startupCatalog(
          ContentType.movies,
          const Duration(seconds: 5),
        );
        expect(rows.single.name, 'Film');
        expect(
          (await provider.resolvePlayback(rows.single)).alternatives,
          hasLength(1),
        );
      } finally {
        provider.dispose();
        await server.close(force: true);
      }
    },
  );

  test(
    'simultaneous dashboard guide requests share work until completion',
    () async {
      final client = FixtureClient();
      addTearDown(client.dispose);
      final provider = XtreamProvider(client);
      const channel = ContentItem(
        id: '42',
        name: 'News',
        type: ContentType.live,
      );
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      client.fixture = {
        'epg_listings': [
          {
            'start_timestamp': now - 120,
            'stop_timestamp': now + 120,
            'title': 'News hour',
          },
        ],
      };
      final featured = provider.getEpg(channel);
      expect(provider.getEpg(channel), same(featured));
      expect((await featured).single.title, 'News hour');
      final refresh = provider.getEpg(channel);
      expect(refresh, isNot(same(featured)));
      await refresh;
    },
  );

  test(
    'catalogue refresh replaces and clears alternate playback URLs',
    () async {
      final client = FixtureClient();
      addTearDown(client.dispose);
      final provider = XtreamProvider(client);
      for (final url in [
        'https://example.org/test',
        'https://example.org/new',
        '',
      ]) {
        client.fixture = [
          {'stream_id': 42, 'name': 'Movie', 'direct_source': url},
        ];
        final movie = (await provider.getAllItems(ContentType.movies)).single;
        final source = await provider.resolvePlayback(movie);
        expect(source.alternatives, hasLength(url.isEmpty ? 0 : 1));
        if (url.isNotEmpty) {
          expect(source.alternatives.single.source.uri.toString(), url);
        }
      }
    },
  );

  test(
    'series catalog retains valid provider ratings and release years',
    () async {
      final client = FixtureClient()
        ..fixture = [
          {
            'series_id': 1,
            'name': 'Rated series',
            'rating': '8.7',
            'releaseDate': '2023-01-15',
          },
          {
            'series_id': 2,
            'name': 'Unknown rating',
            'rating': 'NaN',
            'releaseDate': '',
          },
          {'series_id': 3, 'name': 'Invalid scale', 'rating': '87'},
        ];
      final provider = XtreamProvider(client);
      final rows = await provider.getItems(
        const Category('7', 'Drama', ContentType.series),
      );
      expect(rows.first.rating, 8.7);
      expect(rows.first.releaseYear, 2023);
      expect(rows[1].rating, isNull);
      expect(rows[1].releaseYear, isNull);
      expect(rows[2].rating, isNull);
      provider.dispose();
    },
  );

  late FixtureClient client;
  late XtreamProvider provider;
  setUp(() {
    client = FixtureClient();
    provider = XtreamProvider(client);
  });
  tearDown(() => provider.dispose());
  test(
    'live playback defaults to TS and respects an explicit provider format',
    () async {
      const live = ContentItem(
        id: '42',
        name: 'Channel',
        type: ContentType.live,
      );
      final source = await provider.resolvePlayback(live);
      expect(source.uri.pathSegments.last, '42.ts');
      expect(source.isLive, isTrue);
      expect(source.headers['User-Agent'], contains('VLC'));
      const hls = ContentItem(
        id: '43',
        name: 'HLS channel',
        type: ContentType.live,
        extension: 'm3u8',
      );
      expect(
        (await provider.resolvePlayback(hls)).uri.pathSegments.last,
        '43.m3u8',
      );
    },
  );
  test(
    'recent catalog maps timestamps, sorts and excludes unknown dates',
    () async {
      for (final type in [ContentType.movies, ContentType.series]) {
        client.fixture = [
          {'stream_id': 1, 'series_id': 1, 'name': 'Old', 'added': '100'},
          {'stream_id': 2, 'series_id': 2, 'name': 'New', 'added': 200},
          {
            'stream_id': 3,
            'series_id': 3,
            'name': 'Unknown',
            'added': 'invalid',
          },
          {
            'stream_id': 4,
            'series_id': 4,
            'name': 'Updated',
            'last_modified': '300',
          },
        ];
        final catalog = await provider.getAllItems(type);
        final recent = recentlyAdded([...catalog, catalog.first]);
        expect(recent.map((item) => item.name), ['New', 'Old']);
        expect(
          catalog[1].addedAt,
          DateTime.fromMillisecondsSinceEpoch(200000, isUtc: true),
        );
        expect(client.lastParams, isEmpty);
      }
    },
  );
  test(
    'recent titles use the newest duplicate and normalize date formats',
    () async {
      client.fixture = [
        {'series_id': 1, 'name': 'Older', 'added': '1700000000'},
        {
          'series_id': 2,
          'name': 'Middle',
          'date_added': '2024-01-01T00:00:00Z',
        },
        {'series_id': 1, 'name': 'Newest', 'added_at': 1710000000000},
      ];
      final rows = await provider.getAllItems(ContentType.series);
      expect(recentlyAdded(rows).map((e) => e.name), ['Newest', 'Middle']);
    },
  );
  test('catalog search omits category filter for movies and series', () async {
    for (final type in [ContentType.movies, ContentType.series]) {
      client.fixture = [
        {'stream_id': 42, 'series_id': 42, 'name': 'Across categories'},
      ];
      final items = await provider.getAllItems(type);
      expect(items.single.name, 'Across categories');
      expect(client.lastParams, isEmpty);
      expect(
        client.lastAction,
        type == ContentType.movies ? 'get_vod_streams' : 'get_series',
      );
    }
  });
  test(
    'login distinguishes provider limits without exposing the response',
    () async {
      for (final kind in ['connections', 'requests']) {
        client.fixture = {'error': 'Too many $kind per IP: secret'};
        await expectLater(
          provider.connect(),
          throwsA(
            isA<ProviderException>().having(
              (e) => e.message,
              'safe guidance',
              allOf(contains(kind), isNot(contains('secret'))),
            ),
          ),
        );
      }
    },
  );
  test('auth rejection is distinct from successful transport', () async {
    client.fixture = {
      'user_info': {'auth': 0},
    };
    await expectLater(provider.connect(), throwsA(isA<ProviderException>()));
    client.fixture = {
      'user_info': {
        'auth': '1',
        'username': 'demo',
        'status': 'Active',
        'password': 'secret',
        'exp_date': '1735689600',
      },
    };
    final account = await provider.connect();
    expect(account.username, 'demo');
    expect(account.expiresAt, DateTime.utc(2025));
  });
  test('category actions and IDs map to provider-independent models', () async {
    for (final type in ContentType.values) {
      client.fixture = [
        {'category_id': 7, 'category_name': 'English'},
      ];
      final categories = await provider.getCategories(type);
      expect(categories.single.id, '7');
      expect(categories.single.type, type);
      expect(client.lastAction, switch (type) {
        ContentType.live => 'get_live_categories',
        ContentType.movies => 'get_vod_categories',
        ContentType.series => 'get_series_categories',
      });
      client.fixture = [
        {'stream_id': 42, 'series_id': 42, 'name': 'Example'},
      ];
      expect((await provider.getItems(categories.single)).single.id, '42');
      expect(client.lastParams, {'category_id': '7'});
    }
  });
  test(
    'series seasons and episode IDs drive playback, not series IDs',
    () async {
      const item = ContentItem(
        id: '99',
        name: 'Series',
        type: ContentType.series,
      );
      client.fixture = {
        'info': {'plot': 'Synopsis'},
        'episodes': {
          '2': [
            {
              'id': 52,
              'episode_num': 2,
              'title': 'Second',
              'container_extension': 'mkv',
            },
          ],
          '1': [
            {
              'id': 50,
              'episode_num': 1,
              'title': 'Pilot',
              'container_extension': 'mp4',
            },
          ],
        },
      };
      final result = await provider.getSeriesDetails(item);
      expect(result.episodes.first.id, '50');
      expect(client.lastParams, {'series_id': '99'});
      final source = await provider.resolvePlayback(
        item,
        episode: result.episodes.first,
      );
      expect(source.uri.pathSegments, [
        'prefix',
        'series',
        'user name',
        'p/a',
        '50.mp4',
      ]);
      await expectLater(
        provider.resolvePlayback(item),
        throwsA(isA<ProviderException>()),
      );
    },
  );
  test(
    'episode metadata and incomplete provider records are parsed defensively',
    () async {
      const series = ContentItem(
        id: '9',
        name: 'Series',
        type: ContentType.series,
      );
      client.fixture = {
        'info': {},
        'episodes': {
          '0': [
            {
              'id': 'special',
              'episode_num': 1,
              'info': {
                'plot': 'Special synopsis',
                'duration_secs': 2490,
                'air_date': '2024-01-01',
                'movie_image': 'https://example.com/still.jpg',
              },
            },
            {'title': 'Unplayable missing ID'},
            null,
          ],
          '2': null,
        },
      };
      final result = await provider.getSeriesDetails(series);
      expect(result.episodes.length, 1);
      final episode = result.episodes.single;
      expect(episode.id, 'special');
      expect(episode.season, 0);
      expect(episode.synopsis, 'Special synopsis');
      expect(episode.duration, '0:41:30');
      expect(episode.airDate, '2024-01-01');
      expect(episode.artwork!.path, '/still.jpg');
      expect(episode.extension, 'mp4');
      client.fixture = {
        'episodes': [
          {
            'id': 'flat',
            'season': 3,
            'episode_num': 2,
            'title': 'Flat episode',
          },
        ],
      };
      expect(
        (await provider.getSeriesDetails(series)).episodes.single.season,
        3,
      );
      client.fixture = <String, dynamic>{};
      expect((await provider.getSeriesDetails(series)).episodes, isEmpty);
    },
  );
  test('movie details retain the provider container extension', () async {
    const item = ContentItem(id: '42', name: 'Movie', type: ContentType.movies);
    client.fixture = {
      'movie_data': {'container_extension': 'mkv'},
      'info': {'plot': 'Synopsis'},
    };
    final details = await provider.getMovieDetails(item);
    final source = await provider.resolvePlayback(details.item);
    expect(source.uri.pathSegments.last, '42.mkv');
    expect(client.lastParams, {'vod_id': '42'});
  });
  test('transport loads series JSON above the former 2 MB limit', () async {
    final server = await io.HttpServer.bind(io.InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.headers.contentType = io.ContentType.json;
      request.response.write(
        jsonEncode([
          {'series_id': 42, 'name': 'Large', 'plot': 'x' * 2100000},
        ]),
      );
      request.response.close();
    });
    final transport = XtreamClient(
      ProviderConfig(
        providerId: 'xtream',
        server: 'http://127.0.0.1:${server.port}',
        username: 'demo',
        password: 'secret',
      ),
    );
    try {
      final rows = await transport.request(
        action: 'get_series',
        params: {'category_id': '7'},
      );
      expect(rows, isA<List>());
      final worker = await transport.request(
        action: 'get_series',
        transform: (_) => Isolate.current.controlPort,
      );
      expect(worker, isNot(Isolate.current.controlPort));
      final items = await XtreamProvider(
        transport,
      ).getAllItems(ContentType.series);
      expect(items.single.name, 'Large');
      await expectLater(transport.request(), throwsA(isA<ProviderException>()));
    } finally {
      transport.dispose();
      await server.close(force: true);
    }
  });
}
