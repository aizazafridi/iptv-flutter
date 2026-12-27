import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:iptv_flutter/presentation/cloud_sync_settings.dart';
import 'package:iptv_flutter/data/app_storage.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_flutter/cloud/cloud_sync.dart';
import 'package:iptv_flutter/cloud/google_tv_auth.dart';
import 'package:iptv_flutter/cloud/local_sync_adapter.dart';
import 'package:iptv_flutter/cloud/sync_categories.dart';
import 'package:iptv_flutter/cloud/sync_config.dart';
import 'package:iptv_flutter/cloud/sync_crypto.dart';
import 'package:iptv_flutter/cloud/sync_document.dart';
import 'package:iptv_flutter/application/provider_registry.dart';
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/credential_store.dart';

const storage = FlutterSecureStorage();
const password = 'a long sync passphrase';
const first = '11111111111111111111111111111111',
    second = '22222222222222222222222222222222';
Map<String, dynamic> profile(String id) => {
  'id': id,
  'name': 'Alice',
  'avatar': 2,
  'avatarSet': 'photos-v1',
  'config': {
    'providerId': 'xtream',
    'server': 'https://private.example/test',
    'username': 'user-secret',
    'password': 'sensitive',
    'profileId': id,
  },
};
Map<String, dynamic> item(String type, String id) => {
  'type': type,
  'id': id,
  'name': 'Test',
};
Map<String, dynamic> progress(int ms, String time) => {
  ...item('series', '42'),
  'episode': {
    'id': '53',
    'title': 'Test',
    'season': 1,
    'number': 2,
    'extension': 'mp4',
  },
  'position': ms,
  'duration': 15000,
  'updated': time,
};

class DriveFixture {
  final files = <String, Map<String, dynamic>>{};
  final binary = <String, List<int>>{};
  final bodies = <String, String>{};
  bool offline = false, interrupt = false;
  int downloads = 0;
  late final client = MockClient((req) async {
    if (offline) return http.Response('', 503);
    expect(req.headers['Authorization'], 'Bearer example');
    if (req.url.path.endsWith('/startPageToken')) {
      return http.Response(
        jsonEncode({'startPageToken': files.length.toString()}),
        200,
      );
    }
    if (req.url.path.endsWith('/changes')) {
      final pos = int.parse(req.url.queryParameters['pageToken']!);
      return http.Response(
        jsonEncode({
          'newStartPageToken': files.length.toString(),
          'changes': [
            for (final f in files.values.skip(pos))
              {'fileId': f['id'], 'file': f},
          ],
        }),
        200,
      );
    }
    if (req.method == 'POST') {
      final raw = latin1.decode(req.bodyBytes);
      final lines = raw.split('\r\n');
      final metadata = jsonDecode(lines[3]);
      expect(metadata['parents'], ['appDataFolder']);
      final name = metadata['name'] as String;
      if (interrupt && name.contains('manifest')) return http.Response('', 503);
      final id = 'f${files.length}';
      if (metadata['mimeType'] == 'application/octet-stream') {
        binary[id] = latin1.encode(
          raw.substring(
            lines.take(7).join('\r\n').length + 2,
            raw.lastIndexOf('\r\n--'),
          ),
        );
      } else {
        bodies[id] = lines[7];
      }
      files[id] = {
        'name': name,
        'id': id,
        'version': '1',
        'size': (binary[id]?.length ?? lines[7].length).toString(),
      };
      return http.Response(jsonEncode({'id': id, 'version': '1'}), 200);
    }
    if (req.url.path.endsWith('/files')) {
      expect(req.url.queryParameters['spaces'], 'appDataFolder');
      return http.Response(jsonEncode({'files': files.values.toList()}), 200);
    }
    downloads++;
    final part = binary[req.url.pathSegments.last];
    if (part != null) return http.Response.bytes(part, 200);
    return http.Response(bodies[req.url.pathSegments.last]!, 200);
  });
}

Future<CloudSync> device(
  DriveFixture drive,
  Map<String, String> saved, {
  SyncCrypto? crypto,
}) async {
  FlutterSecureStorage.setMockInitialValues({
    GoogleTvAuth.tokenKey: jsonEncode({
      'access_token': 'example',
      'refresh_token': 'test',
      'expires': '2099-01-01T00:00:00Z',
      'account': 'identity',
    }),
    ...saved,
  });
  final manager = CloudSync(client: drive.client);
  await manager.initialize();
  if (crypto != null) manager.crypto = crypto;
  addTearDown(manager.dispose);
  return manager;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test(
    'Drive restore refreshes matching sessions and exits replaced profiles',
    () async {
      final drive = DriveFixture();
      final crypto = SyncCrypto(password);
      final desktop = await device(drive, {
        'iptv_profiles': jsonEncode([profile('windows')]),
        'resume_positions:windows': jsonEncode([
          progress(5000, '2026-01-02T00:00:00Z'),
        ]),
      }, crypto: crypto);
      desktop.selection.enabled.add(SyncCategory.credentials);
      await desktop.choose(RestoreChoice.merge);
      expect(desktop.error, isNull);
      await desktop.setAutomatic(false);
      for (final id in ['phone', 'windows']) {
        final phone = await device(drive, {
          'iptv_profiles': jsonEncode([profile(id)]),
          'resume_positions:$id': '[]',
        }, crypto: crypto);
        phone.selection.enabled.add(SyncCategory.credentials);
        final session = Session(ProviderRegistry(), const CredentialStore());
        addTearDown(session.dispose);
        await session.initialize();
        final current = session.profiles.single;
        session.activeProfile = current;
        final provider = session.provider = session.registry.create(
          current.config,
        );
        final history = WatchHistory.forProvider(provider);
        expect(await history.entries(), isEmpty);
        phone.onApplied = () =>
            session.reloadSyncedData(phone.local.changedKeys);
        await phone.preparePreview();
        await phone.choose(RestoreChoice.replace);
        expect(phone.error, isNull);
        if (id == 'phone') {
          expect(session.activeProfile, isNull);
          expect(session.provider, isNull);
          expect(await history.entries(), isEmpty);
          session.provider = session.registry.create(
            session.profiles.single.config,
          );
        } else {
          expect(session.provider, same(provider));
        }
        final restored = WatchHistory.forProvider(session.provider!);
        expect(restored.scope, 'windows');
        expect((await restored.entries()).single.position.inMilliseconds, 5000);
        await phone.setAutomatic(false);
      }
    },
  );
  testWidgets('TV displays QR and remote cancel stops polling', (tester) async {
    var count = 0;
    final client = MockClient((request) async {
      count++;
      return http.Response(
        jsonEncode({
          'verification_url': 'https://google.com/device',
          'verification_uri_complete': 'https://google.com/device?code=X',
          'expires_in': 300,
          'interval': 5,
          'device_code': 'd',
          'user_code': 'X',
        }),
        200,
      );
    });
    final auth = GoogleTvAuth(
      client,
      storage,
      clientId: 'tv',
      clientSecret: 'public',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.push(
              c,
              MaterialPageRoute<bool>(
                builder: (_) => GoogleDeviceAuthScreen(auth),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('X'), findsOneWidget);
    expect(find.text('https://google.com/device'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    expect(count, 1);
    client.close();
  });
  test(
    'storage gate rejects stale projection and keeps newer writes',
    () async {
      final adapter = LocalSyncAdapter(storage);
      LocalStorageGate.onWrite = (_) {};
      addTearDown(() => LocalStorageGate.onWrite = null);
      final before = await adapter.read();
      await const AppStorage().write(
        key: 'show_profile_selection',
        value: 'false',
      );
      await expectLater(
        adapter.apply({'show_profile_selection': 'true'}, before),
        throwsA(isA<SyncException>()),
      );
      expect(await storage.read(key: 'show_profile_selection'), 'false');
    },
  );
  test(
    'a completed transaction survives death before journal cleanup',
    () async {
      await storage.write(key: 'show_profile_selection', value: 'true');
      await storage.write(
        key: CloudSync.stateKey,
        value: '{"transaction":"committed"}',
      );
      await storage.write(
        key: LocalSyncAdapter.transactionKey,
        value: '{"_commit":"committed","show_profile_selection":"false"}',
      );
      await LocalSyncAdapter(storage).recover();
      expect(await storage.read(key: 'show_profile_selection'), 'true');
      expect(await storage.read(key: LocalSyncAdapter.transactionKey), isNull);
    },
  );

  test(
    'portable data excludes PIN, credential-bearing IDs, secrets, artwork and hardware',
    () async {
      final id = base64Url.encode(
        utf8.encode(jsonEncode(['provider', 'private.example', 'user-secret'])),
      );
      await storage.write(
        key: 'iptv_profiles',
        value: jsonEncode([profile(id)]),
      );
      await storage.write(
        key: 'category_locks:$id',
        value: '{"password":"123456","hidden":["live:5"]}',
      );
      await storage.write(
        key: 'playback_settings:$id',
        value: '{"seek":10,"hardware":"device"}',
      );
      await storage.write(
        key: 'my_list:$id',
        value: jsonEncode([
          {...item('movies', '1'), 'artwork': 'https://private.example/image'},
        ]),
      );
      await storage.write(key: 'opensubtitles_api_key:$id', value: 'private');
      final adapter = LocalSyncAdapter(storage);
      final before = await adapter.read();
      final selection = SyncSelection();
      final projected = selection.export(before);
      for (final secret in [
        id,
        'private',
        'user-secret',
        'sensitive',
        '123456',
        'hardware',
      ]) {
        expect(jsonEncode(projected), isNot(contains(secret)));
      }
      final doc = SyncDocument()
        ..capture({}, SyncProjection.flatten(projected), first);
      expect(selection.materialize(doc, before), before);
      final fresh = selection.materialize(doc, {});
      expect((fresh['iptv_profiles'] as List).single['config']['server'], '');
      expect(jsonEncode(fresh), isNot(contains('123456')));
    },
  );

  test(
    'concurrent additions, same-field conflict and deletion converge after serialization',
    () {
      Map<String, Object?> view(List items) =>
          SyncProjection.flatten({'my_list:p': items});
      final a = SyncDocument()..capture({}, view([item('live', '1')]), first);
      final b = SyncDocument()
        ..capture({}, view([item('movies', '1')]), second);
      final merged = SyncDocument.copy(a)..merge(b);
      b.merge(a);
      expect(
        canonical(SyncProjection.expand(b)),
        canonical(SyncProjection.expand(merged)),
      );
      final prior = SyncProjection.expand(merged);
      expect(prior['my_list:p'], hasLength(2));
      merged.capture(SyncProjection.flatten(prior), view([]), first);
      final restored = SyncDocument.fromJson(
        jsonDecode(jsonEncode(merged.toJson())),
      )..merge(b);
      expect(SyncProjection.expand(restored)['my_list:p'], isEmpty);
      expect(
        restored.records.values.where((r) => r.value == null),
        hasLength(2),
      );
    },
  );

  test('episode progress resolves by playback timestamp across devices', () {
    SyncDocument make(int ms, String time, String device) =>
        SyncDocument()..capture(
          {},
          SyncProjection.flatten({
            'resume_positions:p': [progress(ms, time)],
          }),
          device,
        );
    final a = make(11000, '2026-01-01T00:00:00Z', first);
    final b = make(1000, '2026-01-02T00:00:00Z', second);
    a.merge(b);
    expect(
      (SyncProjection.expand(a)['resume_positions:p'] as List)
          .single['position'],
      1000,
    );
  });

  test('v1 migration and newer schema rejection', () {
    final data = SyncDocument()
      ..capture({}, SyncProjection.flatten({'browsing_mode': 'lite'}), first);
    final old = data.toJson()
      ..['schemaVersion'] = 1
      ..remove('minimumSchemaVersion');
    for (final row in old['records'].values) {
      row.remove('createdAt');
      row.remove('deletedAt');
    }
    expect(SyncDocument.fromJson(old).toJson()['schemaVersion'], 2);
    expect(
      () => SyncDocument.fromJson({...old, 'schemaVersion': 3}),
      throwsA(isA<SyncException>()),
    );
  });
  test('rollback journal recovers interrupted local restore', () async {
    await storage.write(key: 'browsing_mode', value: 'lite');
    await storage.write(
      key: LocalSyncAdapter.transactionKey,
      value: '{"browsing_mode":"premium","iptv_profiles":null}',
    );
    await LocalSyncAdapter(storage).recover();
    expect(await storage.read(key: 'browsing_mode'), 'premium');
    expect(await storage.read(key: LocalSyncAdapter.transactionKey), isNull);
  });
  test(
    'TV code respects polling, complete URL, refresh, revocation and disconnect',
    () async {
      final delays = <int>[];
      var attempt = 0;
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/about')) {
          return http.Response('{"user":{"permissionId":"A"}}', 200);
        }
        final data = switch (attempt++) {
          0 => {
            'verification_url': 'https://google.com/device',
            'verification_uri_complete': 'https://google.com/device?code=X',
            'expires_in': 300,
            'interval': 5,
            'device_code': 'd',
            'user_code': 'X',
          },
          1 => {'error': 'authorization_pending'},
          2 => {'error': 'slow_down'},
          3 => {
            'scope': GoogleTvConfig.scope,
            'access_token': 'one',
            'refresh_token': 'refresh',
            'expires_in': 3600,
          },
          4 => {'access_token': 'two', 'expires_in': 3600},
          _ => {'error': 'invalid_grant'},
        };
        if (attempt == 1) expect(req.bodyFields['scope'], GoogleTvConfig.scope);
        return http.Response(jsonEncode(data), 200);
      });
      final auth = GoogleTvAuth(
        client,
        storage,
        clientId: 'tv',
        clientSecret: 'public',
        sleep: (d) async {
          delays.add(d.inSeconds);
        },
      );
      final request = await auth.begin();
      expect(request.completeUrl, endsWith('code=X'));
      expect(await auth.authorize(request), isTrue);
      expect(delays, [5, 5, 10]);
      expect(await auth.accessToken(force: true), 'two');
      await expectLater(
        auth.accessToken(force: true),
        throwsA(
          isA<SyncException>().having((e) => e.reconnect, 'expired', true),
        ),
      );
      await auth.disconnect();
      expect(await storage.read(key: GoogleTvAuth.tokenKey), isNull);
    },
  );
  test(
    'mobile grant cannot silently move a queue to a different Drive account',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        GoogleTvAuth.channel,
        (MethodCall call) async => 'granted',
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(GoogleTvAuth.channel, null),
      );
      var account = 'A';
      final auth = GoogleTvAuth(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'user': {'permissionId': account},
            }),
            200,
          ),
        ),
        storage,
      );
      await auth.authorizeMobile();
      account = 'B';
      await expectLater(
        auth.accessToken(force: true),
        throwsA(isA<SyncException>()),
      );
      expect(auth.account, 'A');
    },
  );
  test(
    'encrypted category journal, fresh restore, interrupted publish, restart and offline retry',
    () async {
      final drive = DriveFixture();
      final crypto = SyncCrypto(password);
      final a = await device(drive, {
        'iptv_profiles': jsonEncode([profile('p'), profile('q')]),
        'my_list:p': jsonEncode([item('movies', '1')]),
        'resume_positions:p': jsonEncode([
          progress(5000, '2026-01-02T00:00:00Z'),
        ]),
      }, crypto: crypto);
      a.selection.enabled.add(SyncCategory.credentials);
      await storage.write(key: CloudSync.passphraseKey, value: password);
      await a.choose(RestoreChoice.merge);
      expect(a.error, isNull);
      expect(drive.files.length, 6);
      expect(drive.bodies.values.join(), isNot(contains('sensitive')));
      await a.setAutomatic(false);
      await a.sync();
      final count = drive.downloads;
      await a.sync();
      expect(drive.downloads, count);
      drive.offline = true;
      await storage.write(
        key: 'my_list:p',
        value: jsonEncode([item('movies', '1'), item('live', '2')]),
      );
      await a.sync();
      expect(a.pendingChanges, greaterThan(0));
      final saved = await storage.readAll();
      drive.offline = false;
      final restart = await device(drive, saved, crypto: crypto);
      expect(restart.pendingChanges, greaterThan(0));
      drive.interrupt = true;
      await restart.sync();
      expect(restart.error, isNotNull);
      drive.interrupt = false;
      await restart.sync();
      expect(restart.error, isNull);
      expect(restart.pendingChanges, 0);
      final b = await device(drive, {}, crypto: crypto);
      b.selection.enabled.add(SyncCategory.credentials);
      await b.preparePreview();
      await b.choose(RestoreChoice.replace);
      expect(b.error, isNull);
      final local = await b.local.read();
      expect(local['iptv_profiles'], hasLength(2));
      expect(
        (local['iptv_profiles'] as List).first['config']['password'],
        'sensitive',
      );
      expect(local['my_list:p'], hasLength(2));
      expect(local['resume_positions:p'], hasLength(1));
      await b.disconnect();
      expect(await b.local.read(), local);
      expect(await storage.read(key: CloudSync.stateKey), isNull);
      expect(await storage.read(key: GoogleTvAuth.tokenKey), isNull);
      expect(drive.files, isNotEmpty);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
  test(
    'two independent secure stores merge, pause categories, restore and recover',
    () async {
      final drive = DriveFixture();
      final crypto = SyncCrypto(password);
      final a = await device(drive, {
        'iptv_profiles': jsonEncode([profile('p')]),
      }, crypto: crypto);
      await storage.write(key: CloudSync.passphraseKey, value: password);
      a.selection.enabled.add(SyncCategory.credentials);
      await a.choose(RestoreChoice.merge);
      await a.setAutomatic(false);
      final savedA = await storage.readAll();
      final b = await device(drive, {}, crypto: crypto);
      await b.preparePreview();
      expect(jsonEncode(b.remote.toJson()), isNot(contains('sensitive')));
      await b.choose(RestoreChoice.replace);
      await b.setAutomatic(false);
      await storage.write(key: CloudSync.passphraseKey, value: password);
      await storage.write(
        key: 'my_list:p',
        value: jsonEncode([item('live', '5')]),
      );
      await b.sync();
      expect(b.error, isNull);
      final savedB = await storage.readAll();
      final a2 = await device(drive, savedA, crypto: crypto);
      await storage.write(
        key: 'my_list:p',
        value: jsonEncode([item('movies', '5')]),
      );
      await a2.sync();
      expect(a2.error, isNull);
      expect((await a2.local.read())['my_list:p'], hasLength(2));
      final b2 = await device(drive, savedB, crypto: crypto);
      await b2.toggle(SyncCategory.favorites, false);
      await b2.sync();
      expect((await b2.local.read())['my_list:p'], hasLength(1));
      await b2.toggle(SyncCategory.favorites, true);
      await b2.toggle(SyncCategory.credentials, true);
      await b2.sync();
      expect(b2.error, isNull);
      final data = await b2.local.read();
      expect(data['my_list:p'], hasLength(2));
      expect(
        (data['iptv_profiles'] as List).single['config']['password'],
        'sensitive',
      );
      await storage.write(key: 'my_list:p', value: '[]');
      await b2.preparePreview();
      await b2.choose(RestoreChoice.replace);
      expect((await b2.local.read())['my_list:p'], hasLength(2));
      await b2.undo();
      expect((await b2.local.read())['my_list:p'], isEmpty);
      expect(b2.automatic, isFalse);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'fresh nonces, wrong passphrase and damaged authenticated ciphertext',
    () async {
      final cipher = SyncCrypto(password);
      final text = await cipher.encrypt({'sample': true});
      expect(
        jsonDecode(text)['nonce'],
        isNot(jsonDecode(await cipher.encrypt({'sample': true}))['nonce']),
      );
      await expectLater(
        SyncCrypto('incorrect password').decrypt(text),
        throwsA(isA<SyncException>()),
      );
      final data = jsonDecode(text)..['tag'] = base64Encode(List.filled(16, 0));
      await expectLater(
        cipher.decrypt(jsonEncode(data)),
        throwsA(isA<SyncException>()),
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
