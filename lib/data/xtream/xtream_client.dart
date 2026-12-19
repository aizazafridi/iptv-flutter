import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import '../../domain/models.dart';
import '../server_http_error.dart';

/// Transport shared by Xtream-compatible providers. Replaceable in tests.
class XtreamClient {
  final ProviderConfig config;
  final HttpClient _http;
  late final Uri base;
  XtreamClient(this.config, {HttpClient? http}) : _http = http ?? HttpClient() {
    final uri = Uri.tryParse(config.server.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        config.username.isEmpty ||
        config.password.isEmpty) {
      throw const ProviderException(
        'Enter a valid server URL, username, and password.',
      );
    }
    var path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (path.endsWith('/player_api.php')) {
      path = path.substring(0, path.length - '/player_api.php'.length);
    }
    base = uri.replace(path: path);
    // Guide rows and artwork lookups can otherwise open a socket per request.
    _http
      ..connectionTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 2
      ..idleTimeout = const Duration(seconds: 5);
  }

  // Each feed has a private socket. Its download,
  // JSON decoder and mapper can all be stopped without disrupting playback.
  Future<dynamic> startupFeed(
    String action,
    dynamic Function(dynamic) transform,
    Duration budget, {
    bool batches = false,
  }) async {
    final port = ReceivePort();
    Isolate? worker;
    final clock = Stopwatch()..start();
    try {
      worker = await Isolate.spawn(
        _readFeed,
        (port.sendPort, config, action, transform, batches),
        onExit: port.sendPort,
        onError: port.sendPort,
        debugName: 'profile-feed',
      );
      final result = await port.first.timeout(budget - clock.elapsed);
      if (result == null || result is List) {
        throw const ProviderException('Could not prepare the catalogue.');
      }
      if (result is ProviderException) throw result;
      return result;
    } finally {
      worker?.kill(priority: Isolate.immediate);
      port.close();
    }
  }

  static Future<void> _readFeed(
    (SendPort, ProviderConfig, String, dynamic Function(dynamic), bool) args,
  ) async {
    final (reply, config, action, transform, batches) = args;
    final client = XtreamClient(config);
    dynamic result;
    try {
      result = await client._download(
        client._endpoint(action, const {}),
        50000000,
        transform,
        streamFeed: true,
        batches: batches,
      );
    } catch (_) {
      result = const ProviderException('Could not prepare the catalogue.');
    } finally {
      client.dispose();
    }
    Isolate.exit(reply, result);
  }

  Uri _endpoint(String? action, Map<String, String> params) => base.replace(
    path: '${base.path}/player_api.php',
    queryParameters: {
      'username': config.username,
      'password': config.password,
      'action': ?action,
      ...params,
    },
  );

  /// [transform] runs in the decoder isolate. Pass a static function or a
  /// closure capturing only small, sendable values, never the HTTP client.
  Future<dynamic> request({
    dynamic Function(dynamic)? transform,
    String? action,
    Map<String, String> params = const {},
  }) async {
    final endpoint = _endpoint(action, params);
    final limit =
        {
          'get_live_streams',
          'get_vod_streams',
          'get_series',
          'get_series_info',
        }.contains(action)
        ? 50 * 1000 * 1000
        : 2 * 1000 * 1000;
    try {
      return await _download(
        endpoint,
        limit,
        transform,
      ).timeout(const Duration(seconds: 40));
    } on ProviderException {
      rethrow;
    } catch (_) {
      throw const ProviderException(
        'Cannot reach the server. Check your connection and account settings.',
      );
    }
  }

  Future<dynamic> _download(
    Uri uri,
    int limit,
    dynamic Function(dynamic)? transform, {
    bool streamFeed = false,
    bool batches = false,
  }) async {
    final request = await _http.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'VLC/3.0.21 LibVLC/3.0.21',
    );
    final response = await request.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw serverHttpError(response.statusCode, service: 'Xtream API');
    }
    if (streamFeed) {
      var received = 0;
      final text = response
          .map<List<int>>((chunk) {
            received += chunk.length;
            if (received > limit) {
              throw const ProviderException('Catalogue too large.');
            }
            return chunk;
          })
          .transform(utf8.decoder);
      if (batches) return transform!(catalogBatches(text));
      return transform!(await text.transform(json.decoder).single);
    }
    // Typed chunks avoid expanding a 50 MB response into hundreds of MB of ints.
    final chunks = <Uint8List>[];
    var length = 0;
    await for (final chunk in response) {
      length += chunk.length;
      if (length > limit) {
        throw ProviderException(
          'Response exceeds the ${limit ~/ 1000000} MB limit.',
        );
      }
      chunks.add(chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
    }
    // Avoid joining the entire feed into a second buffer on the UI isolate.
    final payload = TransferableTypedData.fromList(chunks);
    chunks.clear();
    try {
      // Parsing large series lists off the UI isolate keeps navigation responsive.
      return await Isolate.run(() async {
        final data = await _decodePayload(payload);
        return transform == null ? data : transform(data);
      });
    } on ProviderException {
      rethrow;
    } catch (_) {
      throw const ProviderException('Server returned invalid JSON.');
    }
  }

  static Future<dynamic> _decodePayload(TransferableTypedData payload) {
    final bytes = payload.materialize().asUint8List();
    Iterable<List<int>> chunks() sync* {
      const size = 64 * 1024;
      for (int start = 0; start < bytes.length; start += size) {
        yield Uint8List.sublistView(
          bytes,
          start,
          (start + size).clamp(0, bytes.length),
        );
      }
    }

    // Avoid retaining a second, full-sized string while decoding the catalog.
    return Stream.fromIterable(
      chunks(),
    ).transform(utf8.decoder).transform(json.decoder).single;
  }

  Uri stream(String kind, String id, String extension) {
    if (!RegExp(r'^\d+$').hasMatch(id) ||
        !RegExp(r'^[a-zA-Z0-9]+$').hasMatch(extension)) {
      throw const ProviderException(
        'The server returned an invalid playback identifier.',
      );
    }
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((part) => part.isNotEmpty),
        kind,
        config.username,
        config.password,
        '$id.$extension',
      ],
    );
  }

  Uri catchUp(String id, String start, int minutes) {
    if (!RegExp(r'^\d+$').hasMatch(id) ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}:\d{2}-\d{2}$').hasMatch(start) ||
        minutes <= 0) {
      throw const ProviderException('Invalid catch-up programme.');
    }
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((part) => part.isNotEmpty),
        'timeshift',
        config.username,
        config.password,
        '$minutes',
        start,
        '$id.ts',
      ],
    );
  }

  void dispose() => _http.close(force: true);
}

/// Split only at top-level array separators. The JSON decoder still validates
/// every batch, including escaped text and nested arrays from series feeds.
Stream<List<dynamic>> catalogBatches(Stream<String> chunks) async* {
  var depth = 0, count = 0;
  var quoted = false, escaped = false, ended = false, split = false;
  final buffer = StringBuffer();
  await for (final chunk in chunks) {
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      final c = chunk.codeUnitAt(i);
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (c == 92) {
          escaped = true;
        } else if (c == 34) {
          quoted = false;
        }
      } else if (depth == 0) {
        if (c == 32 || c == 9 || c == 10 || c == 13) continue;
        if (ended || c != 91) throw const FormatException('Invalid feed');
        depth++;
      } else if (c == 34) {
        quoted = true;
      } else if (c == 91 || c == 123) {
        depth++;
      } else if (c == 93 || c == 125) {
        if (--depth == 0) ended = true;
      } else if (depth == 1 && c == 44 && ++count == 128) {
        buffer.write(chunk.substring(start, i));
        buffer.write(']');
        yield jsonDecode(buffer.toString()) as List<dynamic>;
        split = true;
        buffer.clear();
        buffer.write('[');
        start = i + 1;
        count = 0;
      }
    }
    buffer.write(chunk.substring(start));
  }
  if (!ended) throw const FormatException('Incomplete feed');
  final tail = jsonDecode(buffer.toString()) as List<dynamic>;
  if (tail.isEmpty && split) throw const FormatException('Trailing comma');
  yield tail;
}
