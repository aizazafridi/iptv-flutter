import 'tmdb_cast_service.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'bounded_cache.dart';

class MusicVideo {
  final Map<String, dynamic> data;
  MusicVideo(this.data);
  String get id => data['id'] as String;
  Map get snippet => data['snippet'] as Map? ?? {};
  String get title => '${snippet['title'] ?? 'Untitled'}';
  String get channel => '${snippet['channelTitle'] ?? ''}';
  String get channelId => '${snippet['channelId'] ?? ''}';
  String get image => '${snippet['thumbnails']?['medium']?['url'] ?? ''}';
  String get duration => '${data['contentDetails']?['duration'] ?? ''}'
      .replaceFirst('PT', '')
      .toLowerCase();
  String get published => '${snippet['publishedAt'] ?? ''}'.split('T').first;
}

class MusicPage {
  final List<MusicVideo> videos;
  final String? next;
  final bool stale;
  MusicPage(this.videos, this.next, {this.stale = false});
}

class MusicRepository {
  static final instance = MusicRepository();
  final String key, base;
  final http.Client client;
  MusicRepository({
    this.key = const String.fromEnvironment('YOUTUBE_API_KEY'),
    this.base = const String.fromEnvironment(
      'YOUTUBE_API_BASE_URL',
      defaultValue: 'https://www.googleapis.com/youtube/v3',
    ),
    http.Client? client,
  }) : client = client ?? http.Client();
  final cache =
      BoundedCache<String, ({Map<String, dynamic> data, DateTime time})>(100);
  final pending = <String, Future<Map<String, dynamic>>>{};
  Future<Map<String, dynamic>> get(
    String path,
    Map<String, String> query,
    Duration ttl,
  ) {
    final identity = '$path:${jsonEncode(query)}';
    final previous = cache[identity];
    if (previous != null && DateTime.now().difference(previous.time) < ttl) {
      return Future.value(previous.data);
    }
    return pending.putIfAbsent(identity, () async {
      try {
        try {
          final file = await TmdbCastService.configured.cacheFile(
            'music:$base:$identity',
          );
          final saved =
              jsonDecode(await file.readAsString()) as Map<String, dynamic>;
          if (DateTime.now().difference(
                DateTime.parse(saved['time'] as String),
              ) <
              ttl) {
            final data = Map<String, dynamic>.from(saved['data'] as Map);
            cache[identity] = (
              data: data,
              time: DateTime.parse(saved['time'] as String),
            );
            return data;
          }
        } catch (_) {}
        if (key.isEmpty && base.contains('googleapis.com')) {
          throw Exception(
            'Music discovery is not configured. Add a YouTube API key.',
          );
        }
        final uri = Uri.parse(
          '$base/$path',
        ).replace(queryParameters: {...query, if (key.isNotEmpty) 'key': key});
        if (uri.scheme != 'https') {
          throw Exception('Music discovery requires HTTPS.');
        }
        final response = await client
            .get(uri)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode != 200) {
          throw Exception(
            response.statusCode == 403
                ? 'YouTube access or quota is unavailable. Please try later.'
                : 'Music videos are temporarily unavailable.',
          );
        }
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        cache[identity] = (data: data, time: DateTime.now());
        try {
          final file = await TmdbCastService.configured.cacheFile(
            'music:$base:$identity',
          );
          await file.parent.create(recursive: true);
          await file.writeAsString(
            jsonEncode({
              'time': DateTime.now().toIso8601String(),
              'data': data,
            }),
          );
        } catch (_) {}
        return data;
      } catch (_) {
        if (previous != null &&
            DateTime.now().difference(previous.time) <
                const Duration(days: 1)) {
          return {...previous.data, '_stale': true};
        }
        rethrow;
      } finally {
        pending.remove(identity);
      }
    });
  }

  Future<MusicPage> browse({
    String query = '',
    String region = 'CA',
    String? channel,
    String? page,
    bool latest = false,
  }) async {
    final trending = query.isEmpty && channel == null && !latest;
    final data = await get(
      trending ? 'videos' : 'search',
      {
        'part': trending ? 'snippet,contentDetails,status' : 'snippet',
        'maxResults': '20',
        'videoCategoryId': '10',
        'regionCode': region,
        if (trending)
          'chart': 'mostPopular'
        else ...{
          'type': 'video',
          'videoEmbeddable': 'true',
          'safeSearch': 'strict',
          'order': latest ? 'date' : 'relevance',
          'q': query.isEmpty ? 'music videos' : query,
        },
        'channelId': ?channel,
        'pageToken': ?page,
      },
      Duration(
        minutes: trending || channel != null
            ? 120
            : latest
            ? 360
            : 30,
      ),
    );
    Map<String, dynamic> metadata = data;
    if (!trending) {
      final ids = (data['items'] as List? ?? [])
          .map((v) => v['id']?['videoId'])
          .whereType<String>()
          .toList();
      if (ids.isEmpty) return MusicPage([], data['nextPageToken'] as String?);
      metadata = await get('videos', {
        'part': 'snippet,contentDetails,status',
        'id': ids.join(','),
      }, const Duration(hours: 24));
    }
    final videos = (metadata['items'] as List? ?? [])
        .whereType<Map>()
        .where(
          (r) =>
              r['id'] is String &&
              RegExp(r'^[\w-]{11}$').hasMatch(r['id']) &&
              r['status']?['embeddable'] != false,
        )
        .map((r) => MusicVideo(Map<String, dynamic>.from(r)))
        .toList();
    return MusicPage(
      videos,
      data['nextPageToken'] as String?,
      stale: data['_stale'] == true || metadata['_stale'] == true,
    );
  }
}
