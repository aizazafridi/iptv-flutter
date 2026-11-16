import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

class RadioStation {
  final String id, name, countryCode, language, streamUrl;
  final String? country, resolvedStreamUrl, logoUrl, homepage, codec;
  final List<String> tags;
  final int? bitrate;
  final bool lastCheckOk;

  const RadioStation({
    required this.id,
    required this.name,
    required this.countryCode,
    required this.language,
    required this.tags,
    required this.streamUrl,
    this.country,
    this.resolvedStreamUrl,
    this.logoUrl,
    this.homepage,
    this.codec,
    this.bitrate,
    this.lastCheckOk = true,
  });

  String get playableUrl => resolvedStreamUrl ?? streamUrl;
  String get subtitle => [
    if ((country ?? '').isNotEmpty) country!,
    if (tags.isNotEmpty) tags.first else if (language.isNotEmpty) language,
  ].join(' • ');

  factory RadioStation.fromJson(Map<String, dynamic> json) {
    String clean(Object? value) => (value ?? '').toString().trim();
    String? safeUrl(Object? value) {
      final raw = clean(value);
      final uri = Uri.tryParse(raw);
      return uri != null && (uri.scheme == 'https' || uri.scheme == 'http')
          ? uri.toString()
          : null;
    }

    final stream = safeUrl(json['url']);
    final resolved = safeUrl(json['url_resolved']);
    return RadioStation(
      id: clean(json['stationuuid']),
      name: clean(json['name']),
      country: clean(json['country']).isEmpty ? null : clean(json['country']),
      countryCode: clean(json['countrycode']).toUpperCase(),
      language: clean(json['language']),
      tags: clean(json['tags'])
          .split(',')
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .take(8)
          .toList(),
      streamUrl: stream ?? resolved ?? '',
      resolvedStreamUrl: resolved,
      logoUrl: safeUrl(json['favicon']),
      homepage: safeUrl(json['homepage']),
      codec: clean(json['codec']).isEmpty ? null : clean(json['codec']),
      bitrate: int.tryParse(clean(json['bitrate'])),
      lastCheckOk:
          json['lastcheckok'] == true ||
          json['lastcheckok'] == 1 ||
          clean(json['lastcheckok']) == '1',
    );
  }

  Map<String, dynamic> toJson() => {
    'stationuuid': id,
    'name': name,
    'country': country,
    'countrycode': countryCode,
    'language': language,
    'tags': tags.join(','),
    'url': streamUrl,
    'url_resolved': resolvedStreamUrl,
    'favicon': logoUrl,
    'homepage': homepage,
    'codec': codec,
    'bitrate': bitrate,
    'lastcheckok': lastCheckOk ? 1 : 0,
  };
}

class RadioPage {
  final List<RadioStation> stations;
  final int offset;
  final bool hasMore;
  final bool stale;
  const RadioPage(
    this.stations,
    this.offset,
    this.hasMore, {
    this.stale = false,
  });
}

class _CacheEntry {
  final DateTime time;
  final List<RadioStation> stations;
  const _CacheEntry(this.time, this.stations);
}

class RadioRepository {
  static final instance = RadioRepository();
  final http.Client client;
  final List<Uri> servers;
  final Duration timeout;
  final Map<String, _CacheEntry> _cache = {};
  final Map<String, Future<List<RadioStation>>> _pending = {};
  int _server = 0;

  RadioRepository({
    http.Client? client,
    List<Uri>? servers,
    this.timeout = const Duration(seconds: 8),
  }) : client = client ?? http.Client(),
       servers =
           servers ??
           const [
             'https://de1.api.radio-browser.info',
             'https://de2.api.radio-browser.info',
             'https://fi1.api.radio-browser.info',
             'https://nl1.api.radio-browser.info',
           ].map(Uri.parse).toList();

  static const headers = {'User-Agent': 'Streamora/0.1'};

  Future<RadioPage> country(
    String code, {
    int offset = 0,
    int limit = 50,
  }) => _page(
    '/json/stations/bycountrycodeexact/${Uri.encodeComponent(code.toUpperCase())}',
    {'hidebroken': 'true', 'order': 'votes', 'reverse': 'true'},
    offset,
    limit,
    const Duration(hours: 8),
  );

  Future<RadioPage> category(
    String value, {
    String field = 'tag',
    int offset = 0,
    int limit = 50,
  }) => search(
    {field: value},
    offset: offset,
    limit: limit,
    cacheFor: const Duration(hours: 6),
  );

  Future<RadioPage> search(
    Map<String, String> filters, {
    int offset = 0,
    int limit = 50,
    Duration cacheFor = const Duration(minutes: 20),
  }) => _page(
    '/json/stations/search',
    {...filters, 'hidebroken': 'true', 'order': 'votes', 'reverse': 'true'},
    offset,
    limit,
    cacheFor,
  );

  /// Radio Browser exposes field-specific filters rather than a single global
  /// query. A submitted search checks each supported metadata field once and
  /// merges results by the stable station UUID.
  Future<RadioPage> searchText(String text, {int limit = 60}) async {
    final query = text.trim();
    if (query.isEmpty) return const RadioPage([], 0, false);
    final perField = (limit / 4).ceil().clamp(10, 30);
    final pages = await Future.wait([
      search({'name': query}, limit: perField),
      search({'country': query}, limit: perField),
      search({'language': query}, limit: perField),
      search({'tag': query}, limit: perField),
    ]);
    final merged = <RadioStation>[];
    for (final page in pages) {
      for (final value in page.stations) {
        if (!merged.any((station) => station.id == value.id)) {
          merged.add(value);
        }
      }
    }
    return RadioPage(
      merged.take(limit).toList(),
      0,
      false,
      stale: pages.any((page) => page.stale),
    );
  }

  Future<RadioPage> _page(
    String path,
    Map<String, String> query,
    int offset,
    int limit,
    Duration ttl,
  ) async {
    final params = {...query, 'offset': '$offset', 'limit': '$limit'};
    final key = '$path?${Uri(queryParameters: params).query}';
    final cached = _cache[key];
    if (cached != null && DateTime.now().difference(cached.time) < ttl) {
      return RadioPage(
        cached.stations,
        offset,
        cached.stations.length == limit,
      );
    }
    try {
      final rows = await (_pending[key] ??= _request(path, params).whenComplete(
        () {
          _pending.remove(key);
        },
      ));
      _cache[key] = _CacheEntry(DateTime.now(), rows);
      if (_cache.length > 100) _cache.remove(_cache.keys.first);
      return RadioPage(rows, offset, rows.length == limit);
    } catch (_) {
      if (cached != null) {
        return RadioPage(
          cached.stations,
          offset,
          cached.stations.length == limit,
          stale: true,
        );
      }
      rethrow;
    }
  }

  Future<List<RadioStation>> _request(
    String path,
    Map<String, String> query,
  ) async {
    Object? last;
    for (var attempt = 0; attempt < servers.length; attempt++) {
      final index = (_server + attempt) % servers.length;
      final base = servers[index];
      final uri = base.replace(path: path, queryParameters: query);
      try {
        final response = await client
            .get(uri, headers: headers)
            .timeout(timeout);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw http.ClientException(
            'Radio service returned ${response.statusCode}',
          );
        }
        final decoded = jsonDecode(response.body);
        if (decoded is! List) {
          throw const FormatException('Invalid radio response');
        }
        _server = index;
        return decoded
            .whereType<Map>()
            .map((v) => RadioStation.fromJson(Map<String, dynamic>.from(v)))
            .where(
              (v) =>
                  v.id.isNotEmpty &&
                  v.name.isNotEmpty &&
                  v.streamUrl.isNotEmpty,
            )
            .fold<List<RadioStation>>([], (all, station) {
              if (!all.any((v) => v.id == station.id)) all.add(station);
              return all;
            });
      } catch (error) {
        last = error;
      }
    }
    throw Exception(
      'Radio stations are temporarily unavailable. ${last ?? ''}'.trim(),
    );
  }

  Future<void> reportClick(String stationId) async {
    if (stationId.isEmpty) return;
    final base = servers[_server % servers.length];
    try {
      await client
          .get(
            base.replace(path: '/json/url/${Uri.encodeComponent(stationId)}'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      // Analytics must never interrupt listening.
    }
  }
}
