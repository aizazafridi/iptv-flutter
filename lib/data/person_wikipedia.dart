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

  Future<Uri?> forCredit(MovieCredit credit) async {
    final name = credit.name.trim();
    final fallback = name.isEmpty
        ? null
        : Uri.https('en.wikipedia.org', '/wiki/Special:Search', {
            'search': name,
          });
    Future<Uri?> resolve() async {
      if (credit.personId != null && tmdb.enabled) {
        try {
          final exact = await lookup(credit.personId);
          if (exact != null) return exact;
        } on Exception {
          // Provider names can still resolve independently of TMDB.
        }
      }
      if (name.isEmpty) return null;
      final director = credit.role.toLowerCase().contains('director');
      final qualifiers = director
          ? ['film director', 'director']
          : ['actor', 'actress'];
      final result = await (fetch ?? _fetch)(
        Uri.https('en.wikipedia.org', '/w/api.php', {
          'action': 'query',
          'format': 'json',
          'formatversion': '2',
          'redirects': '1',
          'prop': 'description|pageprops',
          'ppprop': 'disambiguation',
          'titles': [
            name,
            for (final qualifier in qualifiers) '$name ($qualifier)',
          ].join('|'),
        }),
      );
      final pages = result['query']?['pages'];
      if (pages is! List) return fallback;
      final matches = <String>{};
      final occupation = director
          ? RegExp(r'\bdirector\b', caseSensitive: false)
          : RegExp(
              r'\b(actor|actress|comedian|performer)\b',
              caseSensitive: false,
            );
      for (final page in pages.whereType<Map>()) {
        final title = page['title'];
        if (title is! String ||
            page.containsKey('missing') ||
            page['pageprops']?['disambiguation'] != null) {
          continue;
        }
        if (occupation.hasMatch(page['description']?.toString() ?? '') ||
            qualifiers.any((q) => title.toLowerCase().endsWith(' ($q)'))) {
          matches.add(title);
        }
      }
      if (matches.length != 1) return fallback;
      return Uri.https(
        'en.wikipedia.org',
        '/wiki/${matches.single.replaceAll(' ', '_')}',
      );
    }

    try {
      return await resolve().timeout(
        const Duration(seconds: 8),
        onTimeout: () => fallback,
      );
    } on Exception {
      return fallback;
    }
  }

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
