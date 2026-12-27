import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_https/ffprobe_kit.dart';
import '../domain/models.dart';
import '../data/recording_vault.dart';

/// Copies compressed media into a local file without re-encoding video.
/// This uses a separate HTTP connection; the provider must allow it.
class FfmpegVideoCapture {
  FFmpegSession? _session;
  Completer<void>? _finished;
  String? _path;
  RecordingCapture? _capture;

  Future<void> start(
    PlaybackSource source,
    Duration position,
    String path,
  ) async {
    if (_session != null) throw StateError('Recording is already active.');
    // Provider URLs contain credentials. Never forward native FFmpeg logs.
    await FFmpegKitConfig.disableLogs();
    final finished = Completer<void>();
    _finished = finished;
    _path = path;
    final headers = source.headers.entries.map((entry) {
      if (entry.key.contains(RegExp(r'[\r\n]')) ||
          entry.value.contains(RegExp(r'[\r\n]'))) {
        throw ArgumentError('Invalid stream header.');
      }
      return '${entry.key}: ${entry.value}\r\n';
    }).join();
    final capture = _capture = await RecordingCapture.open(File(path));
    try {
      _session = await FFmpegKit.executeWithArgumentsAsync(
        [
          '-hide_banner',
          '-loglevel',
          'quiet',
          '-nostdin',
          '-y',
          if (!source.isLive) ...[
            '-re',
            '-ss',
            (position.inMilliseconds / 1000).toStringAsFixed(3),
          ],
          if (source.isLive &&
              ['http', 'https'].contains(source.uri.scheme)) ...[
            '-rw_timeout',
            '10000000',
          ],
          if (headers.isNotEmpty) ...['-headers', headers],
          '-i',
          source.uri.toString(),
          '-map',
          '0:v?',
          '-map',
          '0:a?',
          '-c',
          'copy',
          '-avoid_negative_ts',
          'make_zero',
          '-flush_packets',
          '1',
          '-f',
          'matroska',
          '-cluster_time_limit',
          '1000',
          '-method',
          'POST',
          capture.uri.toString(),
        ],
        (_) {
          if (!finished.isCompleted) finished.complete();
        },
      );
      for (var attempt = 0; attempt < 150; attempt++) {
        if (capture.received && !capture.failed) return;
        if (capture.failed) break;
        if (finished.isCompleted) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      throw StateError('The provider could not start this recording.');
    } catch (_) {
      try {
        await stop();
      } finally {
        await capture.close();
      }
      rethrow;
    }
  }

  Future<void> stop() async {
    final session = _session;
    if (session == null) return;
    final capture = _capture!;
    try {
      if (!_finished!.isCompleted) {
        await FFmpegKit.cancel(session.getSessionId());
      }
      await _finished!.future.timeout(const Duration(seconds: 15));
      final size = await capture.finish();
      final stream = await RecordingStream.serve(File(_path!), size);
      try {
        final probe = await FFprobeKit.getMediaInformation(
          stream.uri.toString(),
        );
        // A streaming Matroska muxer cannot seek back to write duration.
        if (probe.getMediaInformation()?.getStreams().isNotEmpty != true) {
          throw StateError('The recording contains no playable media.');
        }
      } finally {
        await stream.close();
      }
    } finally {
      await capture.close();
      _session = null;
      _finished = null;
      _capture = null;
      _path = null;
    }
  }
}

/// FFmpeg posts its muxed bytes directly to the encryptor. No raw capture
/// file is created, even if the app is killed during a recording.
class RecordingCapture {
  final HttpServer _server;
  final Uri uri;
  final _done = Completer<int>();
  bool received = false, failed = false, _connected = false;
  RecordingCapture._(this._server, this.uri);

  static Future<RecordingCapture> open(File file) async {
    final vault = await RecordingVault.open(file, create: true);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final capture = RecordingCapture._(
      server,
      RecordingStream.endpoint(server),
    );
    server.listen((request) async {
      final response = request.response;
      try {
        if (request.uri.path != capture.uri.path ||
            request.method != 'POST' ||
            capture._connected) {
          response.statusCode = 404;
          return;
        }
        capture._connected = true;
        Stream<List<int>> packets() async* {
          try {
            await for (final bytes in request) {
              capture.received = true;
              yield bytes;
            }
          } on HttpException {
            // Native cancellation can close HTTP before its terminating chunk.
            if (!capture.received) rethrow;
          }
        }

        try {
          capture._done.complete(await vault.write(file, packets()));
        } catch (_) {
          capture.failed = true;
          capture._done.complete(0);
          response.statusCode = 500;
        }
      } finally {
        try {
          await response.close();
        } catch (_) {}
      }
    });
    return capture;
  }

  Future<int> finish({int minimumBytes = 1024}) async {
    if (!_connected) throw StateError('No recording stream');
    final size = await _done.future.timeout(const Duration(seconds: 15));
    if (size < minimumBytes) throw StateError('Incomplete recording');
    return size;
  }

  Future<void> close() async {
    await _server.close(force: true);
  }
}
