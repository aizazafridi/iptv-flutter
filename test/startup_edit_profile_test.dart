import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/provider_registry.dart';
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/data/credential_store.dart';
import 'package:iptv_flutter/data/server_http_error.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/home_screen.dart';
import 'package:iptv_flutter/presentation/profile_avatar.dart';
import 'widget_test.dart' show FakeProvider;

class _LimitedProvider extends FakeProvider {
  @override
  Future<Account> connect() async =>
      throw const ProviderException('Too many connections');
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test(
    'duplicate login clicks share one attempt and a later retry works',
    () async {
      var calls = 0;
      final registry = ProviderRegistry()
        ..register('xtream', 'Xtream Codes', (_) {
          calls++;
          return _LimitedProvider();
        });
      final session = Session(registry, const CredentialStore());
      const config = ProviderConfig(
        providerId: 'xtream',
        server: 'https://example.com',
        username: 'viewer',
        password: 'test',
      );
      await Future.wait([session.connect(config), session.connect(config)]);
      expect(calls, 1);
      expect(session.error, 'Too many connections');
      await session.connect(config);
      expect(calls, 2);
      session.dispose();
    },
  );
  testWidgets('Fire TV can navigate both avatar arrows and leave the picker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = Session(ProviderRegistry(), const CredentialStore())
      ..loading = false;
    final appearance = AppAppearance();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          session: session,
          appearance: appearance,
          addAccountOnly: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    int avatar() =>
        tester.widget<ProfileAvatar>(find.byType(ProfileAvatar)).index;
    await press(LogicalKeyboardKey.arrowDown);
    final field = FocusManager.instance.primaryFocus;
    await press(LogicalKeyboardKey.arrowLeft);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'previous avatar');
    await press(LogicalKeyboardKey.arrowRight);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'next avatar');
    expect(avatar(), 0);
    await press(LogicalKeyboardKey.select);
    expect(avatar(), 1);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.select);
    expect(avatar(), 0);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    expect(FocusManager.instance.primaryFocus, same(field));
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.arrowUp);
    expect(FocusManager.instance.primaryFocus, same(field));
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.arrowDown);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'submit profile');
    await tester.pumpWidget(const SizedBox());
    session.dispose();
    appearance.dispose();
  });
  test('403 is logged but replaced with provider-contact guidance for users', () {
    final original = debugPrint;
    final lines = <String>[];
    debugPrint = (message, {wrapWidth}) {
      if (message != null) lines.add(message);
    };
    try {
      final error = serverHttpError(403, service: 'Xtream API');
      expect(
        error.message,
        'The server refused the connection. Please contact your server provider.',
      );
      expect(error.message, isNot(contains('403')));
      expect(lines.single, contains('HTTP 403'));
    } finally {
      debugPrint = original;
    }
  });
  testWidgets(
    'startup edit saves a replacement server without signing in or changing profile identity',
    (tester) async {
      var connections = 0;
      final registry = ProviderRegistry()
        ..register('xtream', 'Xtream Codes', (config) {
          connections++;
          return FakeProvider();
        });
      final appearance = AppAppearance();
      const store = CredentialStore();
      final session = Session(registry, store, appearance: appearance);
      await session.initialize();
      final connecting = session.connect(
        const ProviderConfig(
          providerId: 'xtream',
          server: 'https://old.example.com',
          username: 'viewer',
          password: 'secret',
        ),
        name: 'Alex',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await connecting;
      final id = session.activeProfile!.id;
      await session.signOut();
      final before = connections;
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(session: session, appearance: appearance),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage Profiles'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alex'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit profile'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      final fields = tester
          .widgetList<TextFormField>(find.byType(TextFormField))
          .toList();
      fields[1].controller!.text = 'https://new.example.com';
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Manage profiles'), findsOneWidget);
      expect(session.account, isNull);
      expect(connections, before);
      expect(session.profiles.single.id, id);
      expect(session.profiles.single.avatar, 1);
      expect(session.profiles.single.config.server, 'https://new.example.com');
      expect(
        (await store.loadProfiles())!.single.config.server,
        'https://new.example.com',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      appearance.dispose();
    },
  );
}
