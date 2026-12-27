import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import '../domain/models.dart' show PlaybackSource;
import 'broadcast_text.dart';
import 'transport_captions.dart';

/// A session-specific loopback endpoint for one live transport stream.
/// The player receives an opaque local URL without provider credentials. No second provider connection,
/// video transcoding, recordings or on-disk caption files.
class CaptionRelay {
  final Uri uri;
  final Isolate _worker;
  final ReceivePort _events;
  CaptionRelay._(this.uri, this._worker, this._events);

  static bool accepts(PlaybackSource source) =>
      source.isLive &&
      (source.uri.scheme == 'http' || source.uri.scheme == 'https') &&
      source.uri.path.toLowerCase().endsWith('.ts');

  static Future<CaptionRelay?> start(
    PlaybackSource source,
    CaptionSink sink, {
    void Function()? onDvb,
  }) async {
    if (!accepts(source)) return null;
    final events = ReceivePort();
    final ready = Completer<Uri?>();
    events.listen((event) {
      if (event == true) onDvb?.call();
      if (event is Uri && !ready.isCompleted) {
        ready.complete(event);
      }
      if (event == null && !ready.isCompleted) ready.complete(null);
      if (event case (String service, int time, String text)) {
        sink(service, time, text);
      }
    });
    Isolate? worker;
    try {
      worker = await Isolate.spawn(
        _serve,
        (events.sendPort, source.uri, source.headers),
        onExit: events.sendPort,
        debugName: 'Live transport captions',
      );
      final uri = await ready.future.timeout(const Duration(seconds: 2));
      if (uri != null) return CaptionRelay._(uri, worker, events);
    } catch (_) {
      /* Use direct playback if the local listener is unavailable. */
    }
    events.close();
    worker?.kill(priority: Isolate.immediate);
    return null;
  }

  void close() {
    _events.close();
    _worker.kill(priority: Isolate.immediate);
  }

  static Future<void> _serve((SendPort, Uri, Map<String, String>) args) async {
    final (port, upstream, headers) = args;
    final random = Random.secure();
    final path =
        '/${List.generate(24, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}.ts';
    late final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    } catch (_) {
      return;
    }
    final endpoint = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: server.port,
      path: path,
    );
    port.send(endpoint);
    bool busy = false;
    await for (final request in server) {
      final response = request.response;
      if (request.uri.path != path ||
          request.headers.host != endpoint.host ||
          request.method != 'GET' ||
          busy) {
        response.statusCode = 404;
        unawaited(response.close().catchError((_) {}));
        continue;
      }
      busy = true;
      unawaited(
        _forward(upstream, headers, response, port).whenComplete(() {
          busy = false;
        }),
      );
    }
  }

  static Future<void> _forward(
    Uri uri,
    Map<String, String> headers,
    HttpResponse out,
    SendPort port,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..userAgent = 'VLC/3.0.21 LibVLC/3.0.21';
    bool sent = false;
    try {
      final req = await client.getUrl(uri);
      headers.forEach(req.headers.set);
      final source = await req.close().timeout(const Duration(seconds: 15));
      if (source.statusCode != 200 && source.statusCode != 206) {
        out.statusCode = source.statusCode;
        return;
      }
      out.headers.contentType = ContentType('video', 'mp2t');
      out.headers.set('Cache-Control', 'no-store');
      out.headers.set('Accept-Ranges', 'none');
      out.bufferOutput = false;
      TransportCaptions? scanner = TransportCaptions(
        (id, ms, text) => port.send((id, ms, text)),
        onDvb: () => port.send(true),
      );
      sent = true;
      await out.addStream(
        source.timeout(const Duration(seconds: 15)).map((chunk) {
          try {
            scanner?.add(chunk);
          } catch (_) {
            scanner = null;
          }
          return chunk;
        }),
      );
      scanner?.finish();
    } catch (_) {
      if (!sent) out.statusCode = 502;
    } finally {
      client.close(force: true);
      try {
        await out.close();
      } catch (_) {}
    }
  }
}
