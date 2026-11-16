import 'dart:convert';
import 'dart:io';
import 'bounded_cache.dart';
import 'tmdb_cast_service.dart';

class PersonWikipedia {
  static final instance = PersonWikipedia();
  final TmdbCastService tmdb;
  final Future<Map<String, dynamic>> Function(Uri)? fetch;
  final _cache = BoundedCache<int, Uri>(100);
  PersonWikipedia({TmdbCastService? tmdb, this.fetch})
    : tmdb = tmdb ?? TmdbCastService.configured;

  Future<Uri?> lookup(int? id) async {
    if (id == null || id <= 0) return null;
    final cached = _cache[id];
    if (cached != null) return cached;
    final external = await tmdb.requestData('/person/$id/external_ids');
    final qid = external['wikidata_id'];
    if (qid is! String || !RegExp(r'^Q[1-9][0-9]*$').hasMatch(qid)) return null;
    final data = await (fetch ?? _fetch)(
      Uri.https('www.wikidata.org', '/wiki/Special:EntityData/$qid.json'),
    );
    final title = data['entities']?[qid]?['sitelinks']?['enwiki']?['title'];
    if (title is! String || title.isEmpty) return null;
    return _cache[id] = Uri.https(
      'en.wikipedia.org',
      '/wiki/${title.replaceAll(' ', '_')}',
    );
  }

  Future<Map<String, dynamic>> _fetch(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 8));
      request.headers.set(
        'User-Agent',
        'Streamora/1.0 (actor Wikipedia links)',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200) {
        throw const HttpException('Wikipedia lookup failed');
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 8))) {
        bytes.addAll(chunk);
        if (bytes.length > 4 * 1024 * 1024) {
          throw const FormatException('Response too large');
        }
      }
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }
}
