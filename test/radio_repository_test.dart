import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_flutter/application/radio_library.dart';
import 'package:iptv_flutter/application/radio_playback_service.dart';
import 'package:iptv_flutter/data/radio_repository.dart';

Map<String, dynamic> station({
  String id = 'station-1',
  String name = 'Radio One',
  String country = 'Pakistan',
  String code = 'PK',
  String language = 'urdu',
  String tags = 'music,punjabi',
}) => {
  'stationuuid': id,
  'name': name,
  'country': country,
  'countrycode': code,
  'language': language,
  'tags': tags,
  'url': 'http://streams.example/$id',
  'url_resolved': 'https://streams.example/$id',
  'favicon': 'https://images.example/$id.png',
  'codec': 'MP3',
  'bitrate': 128,
  'lastcheckok': 1,
};

class FakeRadioBackend implements RadioAudioBackend {
  final playingController = StreamController<bool>.broadcast();
  final bufferingController = StreamController<bool>.broadcast();
  final errorController = StreamController<String>.broadcast();
  final opened = <String>[];
  int plays = 0, pauses = 0, stops = 0;
  @override
  Stream<bool> get playing => playingController.stream;
  @override
  Stream<bool> get buffering => bufferingController.stream;
  @override
  Stream<String> get errors => errorController.stream;
  @override
  Future<void> open(String url) async => opened.add(url);
  @override
  Future<void> play() async => plays++;
  @override
  Future<void> pause() async => pauses++;
  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> dispose() async {
    await playingController.close();
    await bufferingController.close();
    await errorController.close();
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('station parsing normalizes metadata and keeps UUID identity', () {
    final value = RadioStation.fromJson(station());
    expect(value.id, 'station-1');
    expect(value.playableUrl, 'https://streams.example/station-1');
    expect(value.countryCode, 'PK');
    expect(value.tags, ['music', 'punjabi']);
    expect(value.bitrate, 128);
    expect(value.lastCheckOk, isTrue);
  });

  test('malformed stations and unsafe URLs are discarded', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode([
          {'stationuuid': '', 'name': 'Missing id', 'url': 'https://x.test'},
          {
            'stationuuid': 'bad',
            'name': 'Unsafe',
            'url': 'javascript:alert(1)',
          },
          station(),
        ]),
        200,
      ),
    );
    final repository = RadioRepository(
      client: client,
      servers: [Uri.parse('https://one.test')],
    );
    final page = await repository.country('PK');
    expect(page.stations.map((v) => v.id), ['station-1']);
  });

  test(
    'country request uses filtering, pagination and speaking agent',
    () async {
      late Uri requested;
      late Map<String, String> headers;
      final repository = RadioRepository(
        client: MockClient((request) async {
          requested = request.url;
          headers = request.headers;
          return http.Response(jsonEncode([station()]), 200);
        }),
        servers: [Uri.parse('https://one.test')],
      );
      await repository.country('pk', offset: 50, limit: 25);
      expect(requested.path, '/json/stations/bycountrycodeexact/PK');
      expect(requested.queryParameters['offset'], '50');
      expect(requested.queryParameters['limit'], '25');
      expect(requested.queryParameters['hidebroken'], 'true');
      expect(headers['user-agent'], 'Streamora/0.1');
    },
  );

  test(
    'search encodes filters and de-duplicates stable station UUIDs',
    () async {
      late Uri requested;
      final repository = RadioRepository(
        client: MockClient((request) async {
          requested = request.url;
          return http.Response(jsonEncode([station(), station()]), 200);
        }),
        servers: [Uri.parse('https://one.test')],
      );
      final page = await repository.search({
        'name': 'BBC Radio',
        'language': 'english',
        'tag': 'news & talk',
      });
      expect(requested.queryParameters['name'], 'BBC Radio');
      expect(requested.queryParameters['language'], 'english');
      expect(requested.queryParameters['tag'], 'news & talk');
      expect(page.stations, hasLength(1));
    },
  );

  test('failed server falls through to the next configured server', () async {
    final hosts = <String>[];
    final repository = RadioRepository(
      client: MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'down.test') {
          return http.Response('unavailable', 503);
        }
        return http.Response(jsonEncode([station()]), 200);
      }),
      servers: [
        Uri.parse('https://down.test'),
        Uri.parse('https://working.test'),
      ],
    );
    final page = await repository.country('PK');
    expect(hosts, ['down.test', 'working.test']);
    expect(page.stations.single.id, 'station-1');
  });

  test('stale cached search is returned during an outage', () async {
    var fail = false;
    final repository = RadioRepository(
      client: MockClient(
        (_) async => fail
            ? http.Response('offline', 503)
            : http.Response(jsonEncode([station()]), 200),
      ),
      servers: [Uri.parse('https://one.test')],
    );
    await repository.search({'name': 'radio'}, cacheFor: Duration.zero);
    fail = true;
    final fallback = await repository.search({
      'name': 'radio',
    }, cacheFor: Duration.zero);
    expect(fallback.stale, isTrue);
    expect(fallback.stations.single.id, 'station-1');
  });

  test('favorites and history persist independently per profile', () async {
    const storage = FlutterSecureStorage();
    final first = RadioLibrary('alice', storage: storage);
    final second = RadioLibrary('bob', storage: storage);
    final value = RadioStation.fromJson(station());
    await first.toggleFavorite(value);
    await first.played(value);
    await first.played(value);

    final reloaded = RadioLibrary('alice', storage: storage);
    await reloaded.load();
    await second.load();
    expect(reloaded.favorites.single.id, value.id);
    expect(reloaded.recent, hasLength(1));
    expect(second.favorites, isEmpty);
    expect(second.recent, isEmpty);

    await reloaded.toggleFavorite(value);
    await reloaded.clearRecent();
    expect(reloaded.favorites, isEmpty);
    expect(reloaded.recent, isEmpty);
  });

  test(
    'playback confirms playing before history and supports pause/stop',
    () async {
      final backend = FakeRadioBackend();
      var clicks = 0, started = 0;
      final repository = RadioRepository(
        client: MockClient((request) async {
          if (request.url.path.startsWith('/json/url/')) clicks++;
          return http.Response('{}', 200);
        }),
        servers: [Uri.parse('https://one.test')],
      );
      final service = RadioPlaybackService(
        backend: backend,
        repository: repository,
      );
      final value = RadioStation.fromJson(station());
      await service.play(value, onStarted: (_) async => started++);
      expect(service.state, RadioPlaybackState.connecting);
      expect(started, 0);
      backend.bufferingController.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(service.state, RadioPlaybackState.connecting);
      backend.playingController.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(service.state, RadioPlaybackState.buffering);
      backend.bufferingController.add(false);
      await Future<void>.delayed(Duration.zero);
      expect(service.state, RadioPlaybackState.playing);
      expect(started, 1);
      await Future<void>.delayed(Duration.zero);
      expect(clicks, 1);

      await service.pause();
      expect(service.state, RadioPlaybackState.paused);
      await service.resume();
      expect(service.state, RadioPlaybackState.connecting);
      await service.stop();
      expect(service.station, isNull);
      expect(service.state, RadioPlaybackState.stopped);
      service.dispose();
    },
  );

  test(
    'buffering end restores playing when the backend remains active',
    () async {
      final backend = FakeRadioBackend();
      final service = RadioPlaybackService(backend: backend);
      await service.play(RadioStation.fromJson(station()));
      backend.playingController.add(true);
      await Future<void>.delayed(Duration.zero);
      backend.bufferingController.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(service.state, RadioPlaybackState.buffering);
      backend.bufferingController.add(false);
      await Future<void>.delayed(Duration.zero);
      expect(service.state, RadioPlaybackState.playing);
      await service.stop();
      service.dispose();
    },
  );

  test(
    'switching station stops the previous stream and invalid URLs fail',
    () async {
      final backend = FakeRadioBackend();
      final service = RadioPlaybackService(backend: backend);
      final first = RadioStation.fromJson(station());
      final second = RadioStation.fromJson(
        station(id: 'station-2', name: 'Two'),
      );
      await service.play(first);
      await service.play(second);
      expect(backend.opened, [first.playableUrl, second.playableUrl]);
      expect(backend.stops, 2);

      const invalid = RadioStation(
        id: 'bad',
        name: 'Bad',
        countryCode: '',
        language: '',
        tags: [],
        streamUrl: 'file:///private/audio',
      );
      await service.play(invalid);
      expect(service.state, RadioPlaybackState.error);
      service.dispose();
    },
  );

  test(
    'sleep timer stops only the radio session and can be cancelled',
    () async {
      final backend = FakeRadioBackend();
      final service = RadioPlaybackService(backend: backend);
      await service.play(RadioStation.fromJson(station()));
      service.setSleepTimer(const Duration(milliseconds: 20));
      expect(service.sleepRemaining, isNotNull);
      service.cancelSleepTimer();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.station, isNotNull);
      service.setSleepTimer(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(service.station, isNull);
      service.dispose();
    },
  );

  test('a stalled stream times out and Play reopens it', () async {
    final backend = FakeRadioBackend();
    final service = RadioPlaybackService(
      backend: backend,
      connectionTimeout: const Duration(milliseconds: 10),
    );
    final value = RadioStation.fromJson(station());
    await service.play(value);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(service.state, RadioPlaybackState.reconnecting);

    await service.resume();
    expect(backend.opened.length, 2);
    expect(backend.plays, 0);
    await service.stop();
    service.dispose();
  });

  test('a failed resolved stream falls back to the original URL', () async {
    final backend = FakeRadioBackend();
    final service = RadioPlaybackService(backend: backend);
    final value = RadioStation.fromJson(station());
    await service.play(value);
    backend.errorController.add('resolved stream failed');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(backend.opened, [value.resolvedStreamUrl, value.streamUrl]);
    await service.stop();
    service.dispose();
  });
}
