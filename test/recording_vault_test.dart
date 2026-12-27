import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/data/recording_vault.dart';
import 'package:iptv_flutter/data/video_recordings.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/playback/ffmpeg_video_capture.dart';

class _Loopback extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File file;
  final bytes = Uint8List(RecordingVault.chunk + 3333)
    ..fillRange(0, RecordingVault.chunk, 72);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('recording-vault');
    file = File.fromUri(root.uri.resolve('video.mkv.enc'));
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'capture writes ciphertext and player supports bounded, suffix and cross-chunk seeks',
    () async {
      final client = _Loopback().createHttpClient(null)
        ..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final capture = await RecordingCapture.open(file);
      addTearDown(capture.close);
      final post = await client.postUrl(capture.uri);
      post.add(bytes);
      await (await post.close()).drain<void>();
      expect(await capture.finish(), bytes.length);
      expect(
        await sha256.bind(file.openRead()).single,
        isNot(sha256.convert(bytes)),
      );
      final server = await RecordingStream.serve(file, bytes.length);
      addTearDown(server.close);
      final bad = await client.getUrl(server.uri.resolve('wrong.mkv'));
      expect((await bad.close()).statusCode, 404);
      for (final (range, start, end) in [
        ('0-7', 0, 8),
        ('524280-524310', 524280, 524311),
        ('-11', bytes.length - 11, bytes.length),
        ('524289-', 524289, bytes.length),
      ]) {
        final get = await client.getUrl(server.uri);
        get.headers.set('Range', 'bytes=$range');
        final response = await get.close();
        expect(response.statusCode, 206);
        expect(response.contentLength, end - start);
        expect(
          await sha256.bind(response).single,
          sha256.convert(bytes.sublist(start, end)),
        );
      }
      final invalid = await client.getUrl(server.uri);
      invalid.headers.set('Range', 'bytes=999999-');
      expect((await invalid.close()).statusCode, 416);
    },
  );

  test(
    'wrong file identity, missing key, tampering and truncation fail closed',
    () async {
      final vault = await RecordingVault.open(file, create: true);
      await vault.write(file, Stream.value(bytes));
      final other = await RecordingVault.open(
        File.fromUri(root.uri.resolve('different.enc')),
      );
      await expectLater(
        other.read(file, bytes.length).drain<void>(),
        throwsA(anything),
      );
      final data = await file.readAsBytes();
      data[32] ^= 1;
      await file.writeAsBytes(data);
      await expectLater(
        vault.read(file, bytes.length).drain<void>(),
        throwsA(anything),
      );
      data[32] ^= 1;
      await file.writeAsBytes(
        data.sublist(0, RecordingVault.chunk + RecordingVault.overhead),
      );
      await expectLater(
        vault.read(file, RecordingVault.chunk).drain<void>(),
        throwsA(anything),
      );
      FlutterSecureStorage.setMockInitialValues({});
      await expectLater(RecordingVault.open(file), throwsStateError);
    },
  );

  test(
    'legacy migration verifies content before removing the original and is restartable',
    () async {
      final store = VideoRecordings('a', rootOverride: root);
      final dir = await store.directory();
      final original = File.fromUri(dir.uri.resolve('123.mkv'));
      final target = await store.file('123');
      final row = VideoRecording(
        id: '123',
        title: 'example',
        item: const ContentItem(
          id: '1',
          name: 'Movie',
          type: ContentType.movies,
        ),
        created: DateTime.now(),
        durationMs: 5000,
        bytes: bytes.length,
      );
      await File.fromUri(dir.uri.resolve('index.json')).writeAsString(
        jsonEncode([
          row.toJson(),
          {...row.toJson(), 'id': '456'},
        ]),
      );
      final second = File.fromUri(dir.uri.resolve('456.mkv'));
      await second.writeAsBytes(bytes);
      await original.writeAsBytes(bytes.sublist(0, 100));
      await store.load();
      expect(store.pendingEncryption, 1);
      expect(await second.exists(), isFalse);
      expect(await (await store.file('456')).exists(), isTrue);
      expect(
        await File.fromUri(dir.uri.resolve('index.json')).exists(),
        isFalse,
      );
      expect(await original.exists(), isTrue);
      await original.writeAsBytes(bytes);
      final restarted = VideoRecordings('a', rootOverride: root);
      await restarted.load();
      expect(restarted.pendingEncryption, 0);
      expect(await original.exists(), isFalse);
      final vault = await RecordingVault.open(target);
      expect(
        await sha256.bind(vault.read(target, bytes.length)).single,
        sha256.convert(bytes),
      );
      await original.writeAsBytes(bytes);
      await VideoRecordings('a', rootOverride: root).load();
      expect(await original.exists(), isFalse);
    },
  );
}
