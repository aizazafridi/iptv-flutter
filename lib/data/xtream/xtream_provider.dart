import '../../application/recent_items.dart';
import 'dart:convert';
import '../../domain/iptv_provider.dart';
import '../../domain/models.dart';
import 'xtream_client.dart';

/// All Xtream response mapping lives here. No raw dictionaries reach a screen.
class XtreamProvider
    implements IptvProvider, EpgProvider, CatchUpProvider, StreamLimitProvider {
  @override
  int? maxConcurrentStreams;
  final XtreamClient client;
  final _directSources = <String, Uri>{};
  @override
  final String displayName;
  XtreamProvider(this.client, {this.displayName = 'Xtream Codes'});
  @override
  Set<ContentType> get supportedTypes => ContentType.values.toSet();

  static Map<String, dynamic> _map(dynamic value) {
    if (value is! Map<String, dynamic>) {
      throw const ProviderException(
        'The server returned an unexpected response.',
      );
    }
    return value;
  }

  static List<dynamic> _list(dynamic value) {
    if (value is! List) {
      throw const ProviderException(
        'The server returned an invalid content list.',
      );
    }
    return value;
  }

  static String _text(dynamic value) => value?.toString() ?? '';
  static String _required(Map<String, dynamic> data, String field) {
    final value = _text(data[field]);
    if (value.isEmpty) {
      throw const ProviderException(
        'The server returned incomplete content information.',
      );
    }
    return value;
  }

  static Uri? _image(dynamic value) {
    final uri = Uri.tryParse(_text(value));
    return uri != null &&
            ['http', 'https'].contains(uri.scheme) &&
            uri.host.isNotEmpty
        ? uri
        : null;
  }

  static double? _rating(dynamic value) {
    final number = double.tryParse(_text(value));
    return number != null && number.isFinite && number >= 0 && number <= 10
        ? number
        : null;
  }

  int _number(dynamic value) => int.tryParse(_text(value)) ?? 0;

  static DateTime? _addedDate(Map row) {
    for (final field in ['added', 'added_at', 'date_added']) {
      final value = row[field];
      if (value == null) continue;
      final raw = _text(value).trim();
      final number = int.tryParse(raw);
      if (number == null) {
        final date = DateTime.tryParse(raw);
        if (date != null) return date.toUtc();
      } else if (number > 0 && number < 8640000000000) {
        return DateTime.fromMillisecondsSinceEpoch(
          number >= 100000000000 ? number : number * 1000,
          isUtc: true,
        );
      }
    }
    return null;
  }

  static DateTime? _timestamp(dynamic value) {
    final seconds = int.tryParse(_text(value));
    if (seconds == null || seconds <= 0 || seconds >= 8640000000000) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  @override
  Future<Account> connect() async {
    final response = await client.request();
    final user = response is Map<String, dynamic>
        ? response['user_info']
        : null;
    if (user is! Map<String, dynamic>) {
      // Some providers return an error object with HTTP 200. Never display
      // their raw response, which can include credentials or a private URL.
      final error = response is Map
          ? _text(response['error'] ?? response['message']).toLowerCase()
          : '';
      if (error.contains('too many connections')) {
        throw const ProviderException(
          'The IPTV server reported too many connections. '
          'Stop any other streams, wait a few minutes, then try again.',
        );
      }
      if (error.contains('too many requests')) {
        throw const ProviderException(
          'The IPTV server is temporarily limiting requests. '
          'Wait a few minutes, then try again.',
        );
      }
      throw const ProviderException(
        'The IPTV server did not return account details. Please try again later.',
      );
    }
    if (_text(user['auth']) != '1') {
      throw const ProviderException(
        'Authentication failed. Check your account credentials.',
      );
    }
    final limit = int.tryParse(_text(user['max_connections']));
    maxConcurrentStreams = limit != null && limit > 0 ? limit : null;
    final timestamp = int.tryParse(_text(user['exp_date']));
    DateTime? expiry;
    if (timestamp != null && timestamp > 0 && timestamp < 8640000000000) {
      expiry = DateTime.fromMillisecondsSinceEpoch(
        timestamp * 1000,
        isUtc: true,
      );
    }
    return Account(_text(user['username']), _text(user['status']), expiry);
  }

  @override
  Future<List<Category>> getCategories(ContentType type) async {
    final action = switch (type) {
      ContentType.live => 'get_live_categories',
      ContentType.movies => 'get_vod_categories',
      ContentType.series => 'get_series_categories',
    };
    return _list(await client.request(action: action)).map((raw) {
      final row = _map(raw);
      return Category(
        _required(row, 'category_id'),
        _required(row, 'category_name'),
        type,
      );
    }).toList();
  }

  @override
  Future<List<ContentItem>> getItems(Category category) =>
      _getItems(category.type, categoryId: category.id);

  @override
  Future<List<ContentItem>> getAllItems(ContentType type) => _getItems(type);

  Future<List<ContentItem>> startupCatalog(ContentType type, Duration budget) =>
      _getItems(type, startupBudget: budget);

  Future<List<ContentItem>> recentFeed(
    ContentType type,
    Duration budget,
    RecentVisibility visibility,
  ) async {
    final (List<ContentItem> items, Map<String, Uri> sources) = await client
        .startupFeed(
          type == ContentType.movies ? 'get_vod_streams' : 'get_series',
          _recentMapper(type, visibility),
          budget,
          batches: true,
        );
    for (final item in items) {
      final key = '${type.name}:${item.id}';
      final direct = sources[item.id];
      if (direct == null) {
        _directSources.remove(key);
      } else {
        _directSources[key] = direct;
      }
    }
    return items;
  }

  static dynamic Function(dynamic) _recentMapper(
    ContentType type,
    RecentVisibility visibility,
  ) =>
      (data) => _recentRows(data as Stream<List<dynamic>>, type, visibility);

  static Future<(List<ContentItem>, Map<String, Uri>)> _recentRows(
    Stream<List<dynamic>> batches,
    ContentType type,
    RecentVisibility visibility,
  ) async {
    final idKey = type == ContentType.movies ? 'stream_id' : 'series_id';
    var useModified = type == ContentType.series;
    var newest = <ContentItem>[];
    final retained = Map<ContentItem, Map<String, dynamic>>.identity();
    await for (final batch in batches) {
      // A real addition date anywhere in the series feed supersedes every
      // last_modified fallback, including those found in earlier batches.
      if (useModified &&
          batch.any((row) => row is Map && _addedDate(row) != null)) {
        useModified = false;
        newest.clear();
        retained.clear();
      }
      final candidates = [...newest];
      for (final row in batch) {
        if (row is! Map<String, dynamic>) continue;
        final id = _text(row[idKey]);
        final category = row['category_id']?.toString();
        if (id.trim().isEmpty ||
            visibility.excludedTitles.contains(id) ||
            (category == null && visibility.requireCategory) ||
            visibility.excludedCategories.contains(category) ||
            visibility.allowedCategories?.contains(category) == false) {
          continue;
        }
        final date = useModified
            ? _timestamp(row['last_modified'])
            : _addedDate(row);
        if (date == null) continue;
        final candidate = ContentItem(
          id: id,
          name: '',
          type: type,
          addedAt: date,
        );
        candidates.add(candidate);
        retained[candidate] = row;
      }
      newest = recentlyAdded(candidates);
      final winners = Set<ContentItem>.identity()..addAll(newest);
      retained.removeWhere((item, _) => !winners.contains(item));
    }
    return _parseCatalog(
      [for (final entry in newest) retained[entry]],
      type,
      null,
    );
  }

  Future<List<ContentItem>> _getItems(
    ContentType type, {
    String? categoryId,
    Duration? startupBudget,
  }) async {
    final action = switch (type) {
      ContentType.live => 'get_live_streams',
      ContentType.movies => 'get_vod_streams',
      ContentType.series => 'get_series',
    };
    final mapper = _catalogMapper(type, categoryId);
    final (
      List<ContentItem> items,
      Map<String, Uri> sources,
    ) = startupBudget == null
        ? await client.request(
            action: action,
            params: {'category_id': ?categoryId},
            transform: mapper,
          )
        : await client.startupFeed(action, mapper, startupBudget);
    // Keep provider-specific playback state here, outside the worker. Most
    // feeds have no direct URLs, so skip the entire merge in that case.
    if (_directSources.isNotEmpty || sources.isNotEmpty) {
      for (var i = 0; i < items.length; i++) {
        if (i > 0 && i % 256 == 0) await Future<void>.delayed(Duration.zero);
        final id = items[i].id;
        final key = '${type.name}:$id';
        final direct = sources[id];
        if (direct == null) {
          _directSources.remove(key);
        } else {
          _directSources[key] = direct;
        }
      }
    }
    return items;
  }

  static dynamic Function(dynamic) _catalogMapper(
    ContentType type,
    String? categoryId,
  ) =>
      (data) => _parseCatalog(data, type, categoryId);

  static (List<ContentItem>, Map<String, Uri>) _parseCatalog(
    dynamic data,
    ContentType type,
    String? categoryId,
  ) {
    final rows = _list(data);
    final sources = <String, Uri>{};
    final idField = type == ContentType.series ? 'series_id' : 'stream_id';
    // Providers sometimes include blank separator entries. Keep valid channels
    // available even when one catalogue entry has no usable identifier.
    final items = <ContentItem>[];
    // Some series feeds expose only last_modified. Never mix updates into
    // the addition order when the feed supplies actual addition dates.
    var useModified = type == ContentType.series;
    for (var i = 0; useModified && i < rows.length; i++) {
      final row = rows[i];
      if (row is Map && _addedDate(row) != null) useModified = false;
    }
    final yearPattern = RegExp(r'\b(?:19|20)\d{2}\b');
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row is! Map<String, dynamic> || _text(row[idField]).trim().isEmpty) {
        continue;
      }
      final direct = _image(row['direct_source']);
      final id = _text(row[idField]);
      if (direct != null) {
        sources[id] = direct;
      } else if (sources.isNotEmpty) {
        sources.remove(id);
      }
      items.add(
        ContentItem(
          tmdbId: int.tryParse(_text(row['tmdb_id'] ?? row['tmdb'])),
          id: _required(
            row,
            type == ContentType.series ? 'series_id' : 'stream_id',
          ),
          name: _text(row['name']).trim().isEmpty
              ? '${type.label} ${row[idField]}'
              : _text(row['name']),
          type: type,
          artwork: _image(row['stream_icon']) ?? _image(row['cover']),
          extension: row['container_extension']?.toString(),
          categoryId: row['category_id']?.toString() ?? categoryId,
          rating: _rating(row['rating']),
          releaseYear: int.tryParse(
            yearPattern
                    .firstMatch(_text(row['releaseDate'] ?? row['releasedate']))
                    ?.group(0) ??
                '',
          ),
          addedAt: useModified
              ? _timestamp(row['last_modified'])
              : _addedDate(row),
        ),
      );
    }
    return (items, sources);
  }

  Uri? _trailer(dynamic value) {
    final text = _text(value).trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty) {
      return uri;
    }
    if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(text)) {
      return Uri.https('www.youtube.com', '/watch', {'v': text});
    }
    return null;
  }

  MediaDetails _details(ContentItem item, Map<String, dynamic> info) {
    return MediaDetails(
      item: item,
      tmdbId: int.tryParse(_text(info['tmdb_id'] ?? info['tmdb'])),
      imdbId: RegExp(
        r'tt\d{7,10}',
      ).firstMatch(_text(info['imdb_id'] ?? info['imdb']))?.group(0),
      synopsis: _text(info['plot'] ?? info['description']),
      genre: _text(info['genre']),
      cast: _text(info['cast']),
      director: _text(info['director']),
      rating: _text(info['rating']),
      releaseDate: _text(info['releasedate'] ?? info['releaseDate']),
      duration: _text(info['duration']),
      ageRating: _text(info['age_rating'] ?? info['mpaa_rating']),
      language: _text(info['language']),
      backdrop: _image(
        info['backdrop_path'] is List
            ? (info['backdrop_path'] as List).firstOrNull
            : info['backdrop_path'],
      ),
      trailer: _trailer(info['youtube_trailer'] ?? info['trailer']),
      artwork:
          _image(info['movie_image']) ??
          _image(info['cover_big']) ??
          _image(info['cover']) ??
          item.artwork,
    );
  }

  @override
  Future<MediaDetails> getMovieDetails(ContentItem movie) async {
    final data = _map(
      await client.request(
        action: 'get_vod_info',
        params: {'vod_id': movie.id},
      ),
    );
    final movieData = _map(data['movie_data']);
    final direct = _image(movieData['direct_source']);
    if (direct != null) {
      _directSources['${movie.type.name}:${movie.id}'] = direct;
    }
    final item = ContentItem(
      id: movie.id,
      name: movie.name,
      type: movie.type,
      artwork: movie.artwork,
      addedAt: movie.addedAt,
      categoryId: movie.categoryId,
      extension:
          movieData['container_extension']?.toString() ?? movie.extension,
    );
    return _details(
      item,
      data['info'] is Map<String, dynamic> ? _map(data['info']) : {},
    );
  }

  Uri? _episodeArtwork(Map<String, dynamic> row) {
    final info = row['info'] is Map ? row['info'] as Map : const {};
    // Empty/invalid fields must not hide another valid provider image.
    for (final value in [
      info['movie_image'],
      info['cover_big'],
      info['cover'],
      info['thumbnail'],
      row['movie_image'],
      row['cover_big'],
      row['cover'],
      row['thumbnail'],
    ]) {
      final image = _image(value);
      if (image != null) return image;
    }
    return null;
  }

  @override
  Future<SeriesDetails> getSeriesDetails(ContentItem series) async {
    final data = _map(
      await client.request(
        action: 'get_series_info',
        params: {'series_id': series.id},
      ),
    );
    final info = data['info'] is Map
        ? Map<String, dynamic>.from(data['info'] as Map)
        : <String, dynamic>{};
    final raw = data['episodes'];
    final groups = <String, dynamic>{};
    if (raw is Map) {
      groups.addAll(Map<String, dynamic>.from(raw));
    } else if (raw is List) {
      for (final row in raw.whereType<Map<String, dynamic>>()) {
        final key = _text(row['season']);
        (groups.putIfAbsent(key, () => <dynamic>[]) as List).add(row);
      }
    }
    final episodes = <Episode>[];
    for (final group in groups.entries) {
      for (final rawEpisode
          in group.value is List ? group.value as List : const []) {
        if (rawEpisode is! Map<String, dynamic>) continue;
        final row = rawEpisode;
        if (_text(row['id']).isEmpty) continue;
        final episodeInfo = row['info'] is Map ? row['info'] as Map : const {};
        final direct = _image(row['direct_source']);
        if (direct != null) _directSources['episode:${row['id']}'] = direct;
        final seconds = _number(episodeInfo['duration_secs']);
        final duration = _text(episodeInfo['duration']).isNotEmpty
            ? _text(episodeInfo['duration'])
            : seconds > 0
            ? '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}'
            : '';
        episodes.add(
          Episode(
            id: _required(row, 'id'),
            title: _text(row['title']).isEmpty
                ? 'Episode ${episodes.length + 1}'
                : _text(row['title']),
            artwork: _episodeArtwork(row) ?? _details(series, info).backdrop,
            synopsis: _text(episodeInfo['plot'] ?? row['plot']),
            duration: duration,
            airDate: _text(
              episodeInfo['air_date'] ??
                  episodeInfo['releasedate'] ??
                  row['air_date'],
            ),
            season: _number(row['season'] ?? group.key),
            number: _number(row['episode_num']),
            extension: _text(row['container_extension']).isEmpty
                ? 'mp4'
                : _text(row['container_extension']),
          ),
        );
      }
    }
    episodes.sort(
      (a, b) => a.season == b.season
          ? a.number.compareTo(b.number)
          : a.season.compareTo(b.season),
    );
    return SeriesDetails(_details(series, info), episodes);
  }

  @override
  Future<PlaybackSource> resolvePlayback(
    ContentItem item, {
    Episode? episode,
  }) async {
    if (item.type == ContentType.series && episode == null) {
      throw const ProviderException('Choose an episode to play.');
    }
    final kind = switch (item.type) {
      ContentType.live => 'live',
      ContentType.movies => 'movie',
      ContentType.series => 'series',
    };
    final primary = PlaybackSource(
      uri: client.stream(
        kind,
        episode?.id ?? item.id,
        episode?.extension ??
            item.extension ??
            (item.type == ContentType.live ? 'ts' : 'mp4'),
      ),
      title: episode == null
          ? item.name
          : '${item.name} · S${episode.season} E${episode.number} · ${episode.title}',
      isLive: item.type == ContentType.live,
      headers: const {'User-Agent': 'VLC/3.0.21 LibVLC/3.0.21'},
    );
    final direct = episode == null
        ? _directSources['${item.type.name}:${item.id}']
        : _directSources['episode:${episode.id}'];
    return PlaybackSource(
      uri: primary.uri,
      title: primary.title,
      isLive: primary.isLive,
      headers: primary.headers,
      alternatives: [
        if (direct != null && direct != primary.uri)
          PlaybackAlternative(
            'Provider alternate stream',
            PlaybackSource(
              uri: direct,
              title: primary.title,
              isLive: primary.isLive,
              headers: primary.headers,
            ),
          ),
      ],
    );
  }

  final _pendingGuides = <String, Future<List<EpgProgramme>>>{};

  @override
  Future<List<EpgProgramme>> getEpg(ContentItem channel) {
    if (channel.type != ContentType.live) return Future.value([]);
    // The featured channel can also be visible in On Now at startup.
    return _pendingGuides.putIfAbsent(
      channel.id,
      () => _loadGuide(channel).whenComplete(() {
        _pendingGuides.remove(channel.id);
      }),
    );
  }

  Future<List<EpgProgramme>> _loadGuide(ContentItem channel) async {
    List<EpgProgramme> short = [];
    try {
      short = await client.request(
        transform: _epgRows,
        action: 'get_short_epg',
        params: {'stream_id': channel.id, 'limit': '100'},
      );
    } on ProviderException {
      /* Try the full guide when short EPG is unsupported. */
    }
    if (short.any((p) => p.isCurrent(DateTime.now()))) return short;
    try {
      final full =
          await client.request(
                transform: _epgRows,
                action: 'get_simple_data_table',
                params: {'stream_id': channel.id},
              )
              as List<EpgProgramme>;
      // Short EPG can omit the current show. Merge full EPG without duplicates.
      final merged = <String, EpgProgramme>{};
      for (final p in [...full, ...short]) {
        merged['${p.start.millisecondsSinceEpoch}:${p.end.millisecondsSinceEpoch}:${p.title}'] =
            p;
      }
      return merged.values.toList()..sort((a, b) => a.start.compareTo(b.start));
    } on ProviderException {
      if (short.isEmpty) rethrow;
      return short;
    }
  }

  @override
  Future<bool> supportsCatchUp(ContentItem channel) async {
    if (channel.type != ContentType.live) return false;
    final rows = _list(
      await client.request(
        action: 'get_live_streams',
        params: {'category_id': ?channel.categoryId},
      ),
    );
    return rows.whereType<Map<String, dynamic>>().any(
      (row) =>
          _text(row['stream_id']) == channel.id &&
          _text(row['tv_archive']) == '1' &&
          (int.tryParse(_text(row['tv_archive_duration'])) ?? 0) > 0,
    );
  }

  @override
  Future<List<EpgProgramme>> getCatchUp(ContentItem channel) async {
    if (channel.type != ContentType.live) return [];
    // Fetch current capabilities even for channels restored from My List.
    final channels = _list(
      await client.request(
        action: 'get_live_streams',
        params: {'category_id': ?channel.categoryId},
      ),
    );
    final matching = channels.whereType<Map<String, dynamic>>().where(
      (row) => _text(row['stream_id']) == channel.id,
    );
    if (matching.isEmpty) return [];
    final row = matching.first;
    final days = int.tryParse(_text(row['tv_archive_duration'])) ?? 0;
    if (_text(row['tv_archive']) != '1' || days <= 0) return [];
    final response = _map(
      await client.request(
        action: 'get_simple_data_table',
        params: {'stream_id': channel.id},
      ),
    );
    final rows = _list(response['epg_listings'] ?? [])
        .whereType<Map<String, dynamic>>()
        .where((row) => _text(row['has_archive']) == '1')
        .toList();
    final now = DateTime.now();
    final earliest = now.subtract(Duration(days: days));
    return _epgRows({'epg_listings': rows})
        .where(
          (p) =>
              p.archiveStart != null &&
              !p.start.isBefore(earliest) &&
              !p.end.isAfter(now),
        )
        .toList()
      ..sort((a, b) => b.start.compareTo(a.start));
  }

  @override
  Future<PlaybackSource> resolveCatchUp(
    ContentItem channel,
    EpgProgramme programme,
  ) async {
    final now = DateTime.now();
    if (channel.type != ContentType.live ||
        programme.archiveStart == null ||
        programme.end.isAfter(now) ||
        !programme.end.isAfter(programme.start)) {
      throw const ProviderException(
        'This programme is not available for catch-up.',
      );
    }
    return PlaybackSource(
      uri: client.catchUp(
        channel.id,
        programme.archiveStart!,
        (programme.end.difference(programme.start).inSeconds / 60).ceil(),
      ),
      title: '${channel.name} ? ${programme.title}',
      headers: const {'User-Agent': 'VLC/3.0.21 LibVLC/3.0.21'},
    );
  }

  static String? _archiveStart(dynamic value) {
    final match = RegExp(
      r'^(\d{4}-\d{2}-\d{2})[ T](\d{2}):(\d{2}):\d{2}$',
    ).firstMatch(_text(value));
    return match == null ? null : '${match[1]}:${match[2]}-${match[3]}';
  }

  // Unix timestamps avoid interpreting the provider's timezone as device time.
  static List<EpgProgramme> _epgRows(dynamic response) {
    final raw = _map(response)['epg_listings'];
    if (raw == null || raw is List && raw.isEmpty) return [];
    final result = <EpgProgramme>[];
    for (final value in _list(raw)) {
      if (value is! Map<String, dynamic>) continue;
      final start = _timestamp(value['start_timestamp']);
      final end = _timestamp(value['stop_timestamp'] ?? value['end_timestamp']);
      // Do not guess a timezone for ambiguous server date strings.
      if (start == null || end == null || !end.isAfter(start)) continue;
      result.add(
        EpgProgramme(
          archiveStart: _archiveStart(value['start']),
          title: _epgTitle(value),
          description: _epgText(value['description']),
          start: start,
          end: end,
        ),
      );
    }
    result.sort((a, b) => a.start.compareTo(b.start));
    return result;
  }

  static String _epgTitle(Map<String, dynamic> row) {
    final title = _epgText(row['title']);
    final description = _epgText(row['description']);
    // Known upstream title contamination; only correct this exact ARY entry
    // when its synopsis explicitly identifies the programme.
    if (row['channel_id'] == 'arydigital.pk' &&
        title == 'Príomhscéalta na Nuachta agus na Gaeltachta' &&
        description.startsWith('Dar-e-Nijaat is a drama')) {
      return 'Dar-e-Nijaat';
    }
    return title;
  }

  static String _epgText(dynamic value) {
    final text = _text(value);
    try {
      final decoded = utf8.decode(base64.decode(base64.normalize(text)));
      if (decoded.runes.any((r) => r < 32 && r != 10 && r != 13 && r != 9)) {
        return text;
      }
      return decoded;
    } catch (_) {
      return text;
    }
  }

  @override
  void dispose() {
    _directSources.clear();
    client.dispose();
  }
}
