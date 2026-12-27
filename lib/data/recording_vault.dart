import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'app_storage.dart';

/// Independent authenticated chunks support random access without a decrypted
/// file. The final chunk is distinguished so truncation cannot change EOF.
class RecordingVault {
  static const chunk = 512 * 1024;
  static const overhead = 12 + 16; // random AES-GCM nonce and tag
  static const _keyName = 'stremora_local_recordings_aes_v1';
  static const _storage = FlutterSecureStorage();
  final List<int> _key;
  final String _context;
  RecordingVault._(this._key, this._context);

  // Sidecars use the same authenticated format as the video. Only small
  // thumbnails and library documents are read in a single allocation.
  static Future<Uint8List> readSmall(File file) async {
    final vault = await open(file);
    final bytes = BytesBuilder(copy: false);
    await for (final data in vault.read(
      file,
      plainLength(await file.length()),
    )) {
      bytes.add(data);
    }
    return bytes.takeBytes();
  }

  static Future<void> saveSmall(File file, List<int> bytes) async {
    final vault = await open(file, create: true);
    final temp = File('${file.path}.tmp');
    try {
      await vault.write(temp, Stream.value(bytes));
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  static Future<File> migrateDocument(File legacy) async {
    final target = File('${legacy.path}.enc');
    if (await legacy.exists()) {
      final bytes = await legacy.readAsBytes();
      if (!await target.exists()) await saveSmall(target, bytes);
      if (!listEquals(bytes, await readSmall(target))) {
        throw const FormatException('Recording metadata verification failed');
      }
      await legacy.delete();
    }
    return target;
  }

  static Future<RecordingVault> open(File target, {bool create = false}) =>
      LocalStorageGate.exclusive(() async {
        var saved = await _storage.read(key: _keyName);
        if (saved == null && create) {
          final key = await AesGcm.with256bits().newSecretKey();
          final value = base64Encode(await key.extractBytes());
          await _storage.write(key: _keyName, value: value);
          saved = await _storage.read(key: _keyName);
          if (saved != value) throw StateError('Cannot save recording key');
        }
        if (saved == null) throw StateError('Recording key unavailable');
        final path = target.uri.pathSegments;
        return RecordingVault._(
          base64Decode(saved),
          jsonEncode(['Stremora-local-v1', path[path.length - 2], path.last]),
        );
      });

  Future<Uint8List> _transform(
    Uint8List data,
    int index,
    bool last,
    bool seal,
  ) => Isolate.run(() async {
    final cipher = AesGcm.with256bits();
    final key = SecretKey(_key);
    final aad = utf8.encode('$_context/$index/$last');
    if (seal) {
      final box = await cipher.encrypt(data, secretKey: key, aad: aad);
      return box.concatenation();
    }
    final box = SecretBox.fromConcatenation(
      data,
      nonceLength: 12,
      macLength: 16,
    );
    return Uint8List.fromList(
      await cipher.decrypt(box, secretKey: key, aad: aad),
    );
  });

  Future<int> write(File file, Stream<List<int>> source) async {
    final out = await file.open(mode: FileMode.write);
    try {
      final buffer = Uint8List(chunk);
      int used = 0, index = 0;
      await for (final data in source) {
        int pos = 0;
        while (pos < data.length) {
          if (used == chunk) {
            await out.writeFrom(await _transform(buffer, index++, false, true));
            used = 0;
          }
          final n = min(chunk - used, data.length - pos);
          buffer.setRange(used, used + n, data, pos);
          pos += n;
          used += n;
        }
      }
      if (used == 0) throw const FileSystemException('Empty recording');
      await out.writeFrom(
        await _transform(
          Uint8List.sublistView(buffer, 0, used),
          index,
          true,
          true,
        ),
      );
      await out.flush();
      return index * chunk + used;
    } finally {
      await out.close();
    }
  }

  static int plainLength(int encoded) {
    final blocks = (encoded + chunk + overhead - 1) ~/ (chunk + overhead);
    final size = encoded - blocks * overhead;
    if (blocks == 0 || size <= (blocks - 1) * chunk) {
      throw const FormatException('Invalid recording size');
    }
    return size;
  }

  Stream<Uint8List> read(
    File file,
    int size, {
    int start = 0,
    int? end,
  }) async* {
    final limit = end ?? size;
    RangeError.checkValidRange(start, limit, size);
    final input = await file.open();
    try {
      if (plainLength(await input.length()) != size) {
        throw const FormatException('Incomplete recording');
      }
      final first = start ~/ chunk;
      await input.setPosition(first * (chunk + overhead));
      for (int index = first; index * chunk < limit; index++) {
        final base = index * chunk;
        final count = min(chunk, size - base);
        final data = await input.read(count + overhead);
        if (data.length != count + overhead) {
          throw const FormatException('Short recording read');
        }
        final plain = await _transform(
          data,
          index,
          base + count == size,
          false,
        );
        yield Uint8List.sublistView(
          plain,
          max(0, start - base),
          min(count, limit - base),
        );
      }
    } finally {
      await input.close();
    }
  }
}

/// A single player or preview owns this loopback-only capability until close.
class RecordingStream {
  final HttpServer _server;
  final Uri uri;
  RecordingStream._(this._server, this.uri);
  static Uri endpoint(HttpServer server) {
    final random = Random.secure();
    final token = base64UrlEncode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    return Uri.parse('http://127.0.0.1:${server.port}/$token.mkv');
  }

  static Future<RecordingStream> serve(File file, int size) async {
    final vault = await RecordingVault.open(file);
    if (RecordingVault.plainLength(await file.length()) != size) {
      throw const FormatException();
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final uri = endpoint(server);
    server.listen((request) async {
      final res = request.response;
      try {
        if (request.uri.path != uri.path ||
            !['GET', 'HEAD'].contains(request.method)) {
          res.statusCode = 404;
          return;
        }
        res.headers.set('Cache-Control', 'no-store');
        res.headers.set('Accept-Ranges', 'bytes');
        res.headers.set('Content-Type', 'video/x-matroska');
        int start = 0, end = size;
        final range = request.headers.value('range');
        if (range != null) {
          final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
          final a = int.tryParse(match?[1] ?? '');
          final b = int.tryParse(match?[2] ?? '');
          start = a ?? max(0, size - (b ?? 0));
          if (a != null && b != null) end = min(size - 1, b) + 1;
          if (start >= end) {
            res.statusCode = 416;
            res.headers.set('Content-Range', 'bytes */$size');
            return;
          }
          res.statusCode = 206;
          res.headers.set('Content-Range', 'bytes $start-${end - 1}/$size');
        }
        res.contentLength = end - start;
        if (request.method == 'GET') {
          await res.addStream(vault.read(file, size, start: start, end: end));
        }
      } catch (_) {
        // A seek can cancel an in-flight request. Authentication errors also
        // terminate the stream without returning any unverified chunk.
        try {
          res.statusCode = 500;
          res.contentLength = 0;
        } catch (_) {}
      } finally {
        try {
          await res.close();
        } catch (_) {}
      }
    });
    return RecordingStream._(server, uri);
  }

  Future<void> close() async {
    await _server.close(force: true);
  }
}
