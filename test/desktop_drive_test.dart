import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_flutter/cloud/cloud_sync.dart';
import 'package:iptv_flutter/cloud/google_desktop.dart';
import 'package:iptv_flutter/cloud/google_tv_auth.dart';
import 'package:iptv_flutter/cloud/recording_sync.dart';
import 'package:iptv_flutter/cloud/sync_categories.dart';
import 'package:iptv_flutter/cloud/sync_config.dart';
import 'package:iptv_flutter/cloud/sync_crypto.dart';
import 'package:iptv_flutter/data/video_recordings.dart';
import 'package:iptv_flutter/data/recording_vault.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'cloud_sync_test.dart'
    show DriveFixture, device, profile, password, storage;

Future<String> callback(Uri url, String state) async {
  final redirect = Uri.parse(url.queryParameters['redirect_uri']!);
  expect(redirect.host, '127.0.0.1');
  final socket = await Socket.connect(redirect.host, redirect.port);
  socket.write(
    'GET /?code=sample&state=$state HTTP/1.1\r\nHost: 127.0.0.1:${redirect.port}\r\nConnection: close\r\n\r\n',
  );
  await socket.flush();
  final result = await utf8.decoder.bind(socket).join();
  socket.destroy();
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  const desktop = GoogleDesktop('desktop-id', 'desktop-value');
  test(
    'desktop loopback rejects mismatched state and refreshes with desktop client',
    () async {
      String? challenge;
      final httpClient = MockClient((req) async {
        if (req.url.path.endsWith('/about')) {
          return http.Response('{"user":{"permissionId":"abc"}}', 200);
        }
        final fields = req.bodyFields;
        expect(fields['client_id'], desktop.id);
        if (fields['grant_type'] == 'refresh_token') {
          expect(fields['refresh_token'], 'refresh');
          return http.Response(
            '{"access_token":"renewed","expires_in":3600}',
            200,
          );
        }
        expect(fields['code'], 'sample');
        expect(
          base64UrlEncode(
            sha256.convert(ascii.encode(fields['code_verifier']!)).bytes,
          ).replaceAll('=', ''),
          challenge,
        );
        return http.Response(
          jsonEncode({
            'access_token': 'initial',
            'refresh_token': 'refresh',
            'expires_in': 3600,
            'scope': GoogleTvConfig.scope,
          }),
          200,
        );
      });
      final auth = GoogleTvAuth(httpClient, storage, desktopClient: desktop);
      final links = <Uri?>[];
      await auth.authorizeDesktop(
        Completer<void>().future,
        onBrowserLink: links.add,
        open: (uri) async {
          expect(links.single, uri);
          expect(uri.queryParameters['prompt'], 'consent');
          expect(uri.queryParameters.containsKey('client_secret'), isFalse);
          expect(uri.queryParameters.containsKey('code_verifier'), isFalse);
          expect(uri.host, 'accounts.google.com');
          expect(uri.queryParameters['scope'], GoogleTvConfig.scope);
          challenge = uri.queryParameters['code_challenge'];
          expect(await callback(uri, 'incorrect'), contains('400 Bad Request'));
          expect(
            await callback(uri, uri.queryParameters['state']!),
            contains('200 OK'),
          );
          return true;
        },
      );
      expect(links.last, isNull);
      expect(auth.account, 'abc');
      final restored = GoogleTvAuth(
        httpClient,
        storage,
        desktopClient: desktop,
      );
      await restored.load();
      expect(await restored.accessToken(force: true), 'renewed');
      await restored.disconnect();
      expect(await storage.read(key: GoogleTvAuth.tokenKey), isNull);
    },
  );
  test('browser cancellation closes the listener', () async {
    late Uri redirect;
    final links = <Uri?>[];
    await expectLater(
      desktop.signIn(
        cancel: Future.value(),
        onBrowserLink: links.add,
        open: (url) async {
          redirect = Uri.parse(url.queryParameters['redirect_uri']!);
          return true;
        },
      ),
      throwsA(isA<SyncException>()),
    );
    expect(links.last, isNull);
    await expectLater(
      Socket.connect(redirect.host, redirect.port),
      throwsA(isA<SocketException>()),
    );
  });
  test(
    'pre-connection selections survive restart and reset on disconnect',
    () async {
      final manager = CloudSync();
      await manager.initialize();
      expect(
        manager.selection.enabled,
        isNot(contains(SyncCategory.recordings)),
      );
      await manager.toggle(SyncCategory.history, false);
      await manager.toggle(SyncCategory.recordings, true);
      manager.dispose();
      final next = CloudSync();
      addTearDown(next.dispose);
      await next.initialize();
      await next.newConnection(preserveSelection: true);
      expect(next.selection.enabled, contains(SyncCategory.recordings));
      expect(next.selection.enabled, isNot(contains(SyncCategory.history)));
      await next.disconnect();
      expect(next.selection.enabled, isNot(contains(SyncCategory.recordings)));
    },
  );
  test(
    'encrypted multi-part video sync, interruption, tampering, restore and local delete',
    () async {
      final root = await Directory.systemTemp.createTemp('stremora-sync-test');
      addTearDown(() => root.delete(recursive: true));
      final drive = DriveFixture();
      final crypto = SyncCrypto(password);
      final source = VideoRecordings(
        'p',
        rootOverride: Directory('${root.path}/source'),
      );
      VideoRecordings.attach('p', source);
      final id = await source.reserve();
      final bytes = Uint8List(RecordingSync.partSize + 6000)
        ..fillRange(0, RecordingSync.partSize, 37);
      final a = await device(drive, {
        'iptv_profiles': jsonEncode([profile('p')]),
      }, crypto: crypto);
      final local = await source.file(id);
      final vault = await RecordingVault.open(local, create: true);
      await vault.write(local, Stream.value(bytes));
      await source.finish(
        id,
        const ContentItem(
          id: 'live',
          name: 'Private title',
          type: ContentType.live,
        ),
        'Private title',
        const Duration(minutes: 2),
      );
      await source.reserve();
      await a.choose(RestoreChoice.merge);
      expect(a.error, isNull);
      expect(drive.binary, isEmpty);
      await a.setAutomatic(false);
      await a.toggle(SyncCategory.recordings, true);
      drive.interrupt = true;
      await a.sync();
      expect(a.error, isNotNull);
      expect(drive.binary.length, 2);
      drive.interrupt = false;
      await a.sync();
      expect(a.error, isNull);
      expect(drive.binary.length, 2);
      expect(drive.bodies.values.join(), isNot(contains('Private title')));
      final target = VideoRecordings(
        'p',
        rootOverride: Directory('${root.path}/target'),
      );
      VideoRecordings.attach('p', target);
      final b = await device(drive, {}, crypto: crypto);
      await b.preparePreview();
      await b.choose(RestoreChoice.replace);
      expect(b.error, isNull);
      await b.setAutomatic(false);
      expect(target.entries, isEmpty);
      await b.toggle(SyncCategory.recordings, true);
      final part = drive.binary.values.last;
      part[50] ^= 1;
      await b.sync();
      expect(b.error, isNotNull);
      expect(target.entries, isEmpty);
      expect(await (await target.file(id)).exists(), isFalse);
      part[50] ^= 1;
      await b.sync();
      expect(b.error, isNull);
      expect(target.entries.single.id, id);
      final restored = await target.file(id);
      expect(
        await sha256.bind(restored.openRead()).single,
        isNot(sha256.convert(bytes)),
      );
      final reader = await RecordingVault.open(restored);
      expect(
        await sha256.bind(reader.read(restored, bytes.length)).single,
        sha256.convert(bytes),
      );
      await target.delete(target.entries.single);
      await b.sync();
      expect(target.entries, isEmpty);
      await b.choose(RestoreChoice.replace);
      expect(target.entries.single.id, id);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
