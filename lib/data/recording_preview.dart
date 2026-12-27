import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/painting.dart'
    show ImageProvider, MemoryImage, FileImage;
import '../playback/ffmpeg_video_capture.dart';
import 'dart:ui' as ui;
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_https/ffprobe_kit.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../domain/models.dart';
import 'artwork_repository.dart';
import 'video_recordings.dart';
import 'recording_vault.dart';
import 'tmdb_artwork_service.dart';

class RecordingPreview {
  final ImageProvider? image;
  final Map<String, String> info;
  final bool missing, logo;
  const RecordingPreview({
    this.image,
    this.info = const {},
    this.missing = false,
    this.logo = false,
  });
}

/// Limit native decoding to one local file at a time, even if two rails
/// simultaneously request the same segment.
class RecordingPreviews {
  final VideoRecordings store;
  RecordingPreviews(this.store);
  final _pending = <String, Future<RecordingPreview>>{};
  static Future<void> _tail = Future.value();
  bool closed = false;

  Future<RecordingPreview> load(VideoRecording row) =>
      _pending.putIfAbsent(row.id, () {
        final job = _tail
            .then((_) => _read(row))
            .catchError((Object _) => const RecordingPreview(missing: true));
        _tail = job.then<void>((_) {});
        return job;
      });

  Future<RecordingPreview> _read(VideoRecording row) async {
    if (closed) return const RecordingPreview();
    final media = await store.file(row.id);
    final thumb = File('${media.path}.jpg.enc');
    final metadata = File('${media.path}.preview.json.enc');
    final info = <String, String>{};
    final available = await media.exists() && await media.length() > 0;
    if (await metadata.exists()) {
      try {
        info.addAll(
          Map<String, String>.from(
            jsonDecode(utf8.decode(await RecordingVault.readSmall(metadata))),
          ),
        );
      } catch (_) {}
    }
    final previousFailure = int.tryParse(info.remove('retryAfter') ?? '') ?? 0;
    final retry = DateTime.now().millisecondsSinceEpoch >= previousFailure;
    if (available &&
        !closed &&
        retry &&
        (!await thumb.exists() || info.isEmpty)) {
      try {
        final stream = await RecordingStream.serve(media, row.bytes);
        try {
          if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
            await _probe(stream.uri, thumb, row, info);
          } else {
            await _desktop(stream.uri, thumb, row, info);
          }
        } finally {
          await stream.close();
        }
      } catch (_) {
        // A damaged frame or unavailable decoder must not block playback.
      }
      if (!closed) {
        final cached = {...info};
        if (!await thumb.exists() || info.isEmpty) {
          cached['retryAfter'] = DateTime.now()
              .add(const Duration(days: 1))
              .millisecondsSinceEpoch
              .toString();
        }
        try {
          await RecordingVault.saveSmall(
            metadata,
            utf8.encode(jsonEncode(cached)),
          );
        } catch (_) {
          // Read-only storage can still supply a playable file.
        }
      }
      if (!await media.exists()) {
        for (final file in [thumb, metadata]) {
          if (await file.exists()) await file.delete();
        }
      }
    }
    if (await thumb.exists() && await thumb.length() > 0) {
      try {
        return RecordingPreview(
          image: MemoryImage(await RecordingVault.readSmall(thumb)),
          info: info,
          missing: !available,
        );
      } catch (_) {
        // A damaged cache entry can be regenerated on the next visit.
        if (await thumb.exists()) await thumb.delete();
      }
    }
    final live = row.item.type == ContentType.live;
    final backdrop = live
        ? null
        : await TmdbArtworkService.configured.cachedBackdrop(row.item);
    for (final artwork in {backdrop, row.item.artwork}) {
      if (artwork == null || artwork.toString().isEmpty) continue;
      try {
        final url = artwork.toString();
        for (final key in {
          ArtworkRepository.variant(url, ArtworkKind.backdrop),
          ArtworkRepository.variant(
            url,
            live ? ArtworkKind.logo : ArtworkKind.episode,
          ),
          url,
        }) {
          final file = artwork.scheme == 'file'
              ? File.fromUri(artwork)
              : (await ArtworkRepository.instance.getFileFromCache(key))?.file;
          if (file == null || !await file.exists()) continue;
          if (!live) {
            final bytes = await ui.ImmutableBuffer.fromFilePath(file.path);
            try {
              final descriptor = await ui.ImageDescriptor.encoded(bytes);
              final landscape = descriptor.width > descriptor.height;
              descriptor.dispose();
              if (!landscape) continue;
            } finally {
              bytes.dispose();
            }
          }
          return RecordingPreview(
            image: FileImage(file),
            info: info,
            missing: !available,
            logo: live,
          );
        }
      } catch (_) {}
    }
    return RecordingPreview(info: info, missing: !available);
  }

  Future<void> _probe(
    Uri media,
    File thumb,
    VideoRecording row,
    Map<String, String> info,
  ) async {
    if (info.isEmpty) {
      final probe = (await FFprobeKit.getMediaInformation(
        media.toString(),
      )).getMediaInformation();
      for (final stream in probe?.getStreams() ?? []) {
        final type = stream.getType();
        final codec = stream.getCodec();
        if (type == 'video') {
          if (codec != null) info['Video codec'] = codec;
          final w = stream.getWidth(), h = stream.getHeight();
          if (w != null && h != null) info['Resolution'] = '$w × $h';
        } else if (type == 'audio' && codec != null) {
          info['Audio codec'] = codec;
        }
      }
      final seconds = double.tryParse(probe?.getDuration() ?? '');
      if (seconds != null && seconds.isFinite && seconds > 0) {
        info['ms'] = (seconds * 1000).round().toString();
      }
    }
    if (closed || await thumb.exists()) return;
    final ms = int.tryParse(info['ms'] ?? '') ?? row.durationMs;
    for (final fraction in [.3, .65, 0.0]) {
      if (closed) break;
      final capture = await RecordingCapture.open(thumb);
      var keep = false;
      try {
        final session = await FFmpegKit.executeWithArguments([
          '-nostdin',
          '-loglevel',
          'error',
          '-y',
          '-ss',
          (ms * fraction / 1000).toStringAsFixed(3),
          '-threads',
          '1',
          '-i',
          media.toString(),
          '-an',
          '-frames:v',
          '1',
          '-vf',
          'scale=480:-2',
          '-q:v',
          '4',
          '-c:v',
          'mjpeg',
          '-f',
          'image2pipe',
          '-method',
          'POST',
          capture.uri.toString(),
        ]);
        if ((await session.getReturnCode())?.isValueSuccess() == true &&
            capture.received) {
          await capture.finish(minimumBytes: 1);
          keep =
              fraction == 0 ||
              !await _dark(await RecordingVault.readSmall(thumb));
          if (keep) return;
        }
      } finally {
        await capture.close();
        if (!keep && await thumb.exists()) await thumb.delete();
      }
    }
  }

  Future<bool> _dark(Uint8List image) async {
    final codec = await ui.instantiateImageCodec(image, targetWidth: 24);
    try {
      final frame = await codec.getNextFrame();
      try {
        final pixels = await frame.image.toByteData();
        if (pixels == null) return false;
        for (var i = 0; i < pixels.lengthInBytes; i += 4) {
          if (pixels.getUint8(i) +
                  pixels.getUint8(i + 1) +
                  pixels.getUint8(i + 2) >
              90) {
            return false;
          }
        }
        return true;
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<void> _desktop(
    Uri media,
    File thumb,
    VideoRecording row,
    Map<String, String> info,
  ) async {
    final player = Player();
    try {
      final controller = VideoController(player);
      await player
          .open(Media(media.toString()), play: false)
          .timeout(const Duration(seconds: 8));
      await controller.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 4),
      );
      final tracks = player.state.tracks;
      final video = tracks.video.where((t) => t.codec != null).firstOrNull;
      final audio = tracks.audio.where((t) => t.codec != null).firstOrNull;
      if (video != null) {
        info['Video codec'] = video.codec!;
        if (video.w != null && video.h != null) {
          info['Resolution'] = '${video.w} × ${video.h}';
        }
      }
      if (audio != null) info['Audio codec'] = audio.codec!;
      final ms = player.state.duration.inMilliseconds;
      if (ms > 0) info['ms'] = ms.toString();
      if (await thumb.exists()) return;
      for (final fraction in [.3, .65]) {
        if (closed) return;
        await player.seek(
          Duration(
            milliseconds: ((ms > 0 ? ms : row.durationMs) * fraction).round(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 220));
        final bytes = await player
            .screenshot(format: 'image/jpeg')
            .timeout(const Duration(seconds: 3));
        if (bytes == null || bytes.isEmpty) continue;
        if (fraction == .65 || !await _dark(bytes)) {
          await RecordingVault.saveSmall(thumb, bytes);
          break;
        }
      }
    } finally {
      await player.dispose();
    }
  }
}
